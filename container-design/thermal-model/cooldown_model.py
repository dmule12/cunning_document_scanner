"""Cooldown estimate for hot coffee in a single-wall steel bottle surrounded by ice.

Lumped model, 1 s time steps. Heat path, in series:
  coffee --natural convection--> steel wall --> meltwater gap --> ice at 0 C
The gap between bottle and ice starts at zero and widens as ice melts.
Correlations: Churchill-Chu (vertical wall) inside the bottle and for an open
bath; MacGregor-Emery (tall vertical cavity) for the meltwater gap, with a
pure-conduction floor. All numbers are estimates, good to roughly +/-30 %.
"""
import math, sys
import numpy as np

# ---- water properties (deg C) -------------------------------------------
_T  = np.array([0, 4, 10, 20, 30, 40, 50, 60, 70, 80, 90.0])
_B  = np.array([-0.68, 0.0, 0.88, 2.07, 3.03, 3.85, 4.57, 5.22, 5.82, 6.40, 6.95]) * 1e-4
_NU = np.array([1.787, 1.567, 1.307, 1.004, 0.801, 0.658, 0.553, 0.475, 0.413, 0.365, 0.326]) * 1e-6
_K  = np.array([0.561, 0.569, 0.580, 0.598, 0.615, 0.631, 0.644, 0.654, 0.663, 0.670, 0.675])
CP, RHO, G = 4186.0, 1000.0, 9.81
def props(T):
    T = min(max(T, 0.0), 90.0)
    beta = abs(float(np.interp(T, _T, _B)))
    nu, k = float(np.interp(T, _T, _NU)), float(np.interp(T, _T, _K))
    alpha = k / (RHO * CP)
    return max(beta, 2e-5), nu, k, alpha, nu / alpha

def h_wall(T_hot, T_cold, L):
    """Natural convection on a vertical wall of height L (Churchill-Chu)."""
    dT = abs(T_hot - T_cold)
    if dT < 1e-6: return 1.0
    beta, nu, k, alpha, Pr = props(0.5 * (T_hot + T_cold))
    Ra = G * beta * dT * L**3 / (nu * alpha)
    Nu = (0.825 + 0.387 * Ra**(1/6) / (1 + (0.492 / Pr)**(9/16))**(8/27))**2
    return Nu * k / L

def h_gap(T_wall, gap, H):
    """Meltwater-filled vertical slot between bottle wall and ice at 0 C."""
    beta, nu, k, alpha, Pr = props(0.5 * T_wall)
    if gap < 1e-5: return 1e5
    Ra = G * beta * max(T_wall, 0) * gap**3 / (nu * alpha)
    Nu = 0.42 * Ra**0.25 * Pr**0.012 * (H / gap)**-0.3 if Ra > 1 else 1.0
    return max(Nu, 1.0) * k / gap

def simulate(body_od_mm, coffee_L=1.2, T0=85.0, mode="frozen", h_forced=None,
             minutes=120, T_ice0=-18.0):
    r_b   = 0.0914 / 2                      # bottle outer radius
    r_bi  = r_b - 0.0005                    # bottle inner radius
    r_in  = body_od_mm / 2000 - 0.0024      # body inner radius
    H_ice = 0.165                           # height of bottle wrapped in ice
    H_cof = coffee_L / 1000 / (math.pi * r_bi**2)
    H     = min(H_ice, H_cof)               # wetted height that faces ice
    A     = 2 * math.pi * r_bi * H
    m_ice = RHO * math.pi * (r_in**2 - r_b**2) * 0.155   # water frozen around the bottle
    L_eff = 334e3 + 2100 * (0 - T_ice0)     # melt + warming the ice from freezer temp
    C_c   = coffee_L * CP + 0.35 * 500      # coffee + steel
    R_s   = 0.0005 / 16.0
    T_c, m_w, T_b, E_melt_sens = T0, 0.0, 0.0, 0.0
    out = []
    for t in range(minutes * 60 + 1):
        out.append((t / 60, T_c, m_ice - m_w if mode != "none" else 0, T_b))
        ice_left = m_ice - m_w > 1e-6
        if mode == "frozen" and ice_left:
            gap = math.sqrt(r_b**2 + (m_w / RHO) / (math.pi * H_ice)) - r_b
            sink = 0.0
            ho = lambda Two: h_gap(Two, gap, H_ice)
        else:                               # liquid bath: slurry at 0 C, or meltwater after the ice is gone
            sink = 0.0 if ice_left else T_b
            ho = lambda Two: (h_forced or h_wall(Two, sink, H_ice))
        # solve for outer wall temperature so flux is continuous through the series path
        lo, hi = sink, T_c
        for _ in range(50):
            Two = 0.5 * (lo + hi)
            q_out = ho(Two) * (Two - sink)
            Twi = Two + q_out * R_s
            q_in = (h_forced or h_wall(T_c, Twi, H)) * (T_c - Twi) if Twi < T_c else -1
            lo, hi = (Two, hi) if q_in > q_out else (lo, Two)
        q = q_out * A                       # W
        T_c -= q / C_c
        if ice_left:
            if mode == "frozen":            # some heat goes into warming the meltwater film
                sens = m_w * CP * 0.5 * Two
                q_ice = q - (sens - E_melt_sens); E_melt_sens = sens
            else:
                q_ice = q
            m_w += max(q_ice, 0) / L_eff
            if m_ice - m_w <= 1e-6: T_b = (E_melt_sens / (m_ice * CP)) if mode == "frozen" else 0.0
        else:
            T_b += q / (m_ice * CP)
    return np.array(out), m_ice, A

def time_to(res, T):
    idx = np.where(res[:, 1] <= T)[0]
    return res[idx[0], 0] if len(idx) else None

if __name__ == "__main__":
    cases = [
        ("Frozen ice sleeve, 127 mm body",            dict(body_od_mm=127, mode="frozen")),
        ("Frozen ice sleeve, 156 mm body",            dict(body_od_mm=156, mode="frozen")),
        ("Ice + water slurry, 156 mm, left alone",    dict(body_od_mm=156, mode="slurry")),
        ("Ice + water slurry, 156 mm, swirled",       dict(body_od_mm=156, mode="slurry", h_forced=2000.0)),
    ]
    targets = [60, 40, 30, 20, 10, 5]
    results = {}
    print(f"{'case':44s} ice kg  " + "  ".join(f"<{T:>2d}C" for T in targets) + "   T@10 T@20 T@30 T@60min  ice gone")
    for name, kw in cases:
        res, m_ice, A = simulate(**kw); results[name] = res
        tt = ["%5.1f" % time_to(res, T) if time_to(res, T) is not None else "   --" for T in targets]
        at = ["%4.1f" % res[int(m * 60), 1] for m in (10, 20, 30, 60)]
        gone = np.where(res[:, 2] <= 1e-6)[0]
        print(f"{name:44s} {m_ice:5.2f}  " + " ".join(tt) + "   " + " ".join(at) + "     " + ("%.0f min" % res[gone[0], 0] if len(gone) else "never"))
    r = results["Frozen ice sleeve, 156 mm body"]
    print("\n156 mm frozen sleeve, cooling rate (C/min) at coffee temp:")
    for T in (80, 60, 40, 30, 20, 10):
        i = np.where(r[:, 1] <= T)[0]
        if len(i) and i[0] >= 30: i = i[0]; print(f"   {T:2d} C: {(r[i-30,1]-r[i+30,1]):.2f} C/min")
    if "--plot" in sys.argv:
        import matplotlib; matplotlib.use("Agg"); import matplotlib.pyplot as plt
        fig, ax = plt.subplots(figsize=(9, 5.5), dpi=160)
        colors = ["#b0b7c3", "#2f6fde", "#e08a1e", "#1a9c6b"]
        for (name, _), c in zip(cases, colors):
            res = results[name]; m = res[:, 0] <= 60
            ax.plot(res[m, 0], res[m, 1], color=c, lw=2.4, label=name)
        ax.set_xlabel("Minutes after pouring"); ax.set_ylabel("Coffee temperature (°C)")
        ax.set_title("Estimated cooldown: 1.2 L coffee at 85 °C in the steel bottle", loc="left", fontsize=12, weight="bold")
        ax.set_xlim(0, 60); ax.set_ylim(0, 90); ax.grid(alpha=0.25)
        for s in ("top", "right"): ax.spines[s].set_visible(False)
        ax.legend(frameon=False, fontsize=9.5)
        fig.text(0.01, 0.01, "Model estimate, roughly ±30 %. Not measured.", fontsize=8, color="#666")
        fig.tight_layout(rect=(0, 0.03, 1, 1)); fig.savefig("cooldown-estimate.png")
