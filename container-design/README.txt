ICE-SLEEVE CONTAINER WITH BOTTLE HOLD-DOWN LID
==============================================

Revision 4, for the LENO 1200 ml / 42 oz single-wall stainless wide-mouth
bottle (Temu listing: 91 mm wide; height without cap measured at 250 mm).

Changes from revision 3: the body is widened from 127 mm to 156 mm
outside diameter, and the lid is rebuilt for the 250 mm bottle height.
Both parts changed, so both need printing. The body is still 180 mm tall.

Water around the bottle, filled to 10 mm below the rim:
  127 mm body   about 0.9 L
  156 mm body   about 1.9 L

Sizes to check against your printer bed and freezer:
  body   156 mm across (157.6 mm across a lug), 180 mm tall
  lid    164.8 mm across, 74 mm tall as printed
  locked assembly: 164.8 mm across, 238 mm to the top of the lid,
  bottle top at about 253 mm (plus the cap)
The lid's skirt goes around the OUTSIDE of the body, so the lid is 8.8 mm
wider than the body. If 156 mm is a hard limit for the printer bed or the
freezer space, set outside_diameter to 147 so the lid comes out at 156.

HOW IT HOLDS THE BOTTLE DOWN
----------------------------
The bottle has no neck ring, so the lid catches its SHOULDER instead.
A twist-lock ring sits on the body rim; a tube rises from it around
the bottle; on top is a plate with a 70 mm hole. The bottle's threads
pass through the hole, its shoulder taper does not. When the bottle tries
to float it rises 10 to 12 mm, the shoulder meets the chamfered edge of
the hole, and the lid, locked to the body by the lugs, stops it.

The plate has three openings and the tube has three side windows, so you
can top up water after locking and the ice has somewhere to expand.

WHY THE DEFAULTS MIGHT BE WRONG (MEASURE BEFORE PRINTING THE LID)
----------------------------------------------------------------
The 250 mm overall height is measured. The neck and shoulder are still
guesses from the product photos: a 58 mm thread diameter, a 20 mm tall
neck and a 25 mm tall shoulder, which puts the end of the straight side
at 205 mm. Stand the bottle on a table and measure these, then edit the
matching parameters:

  bottle_body_diameter    widest diameter of the straight body        (91.4)
  bottle_neck_diameter    outside diameter across the threads         (58)
  bottle_body_height      table to where the straight side ends       (205)
  bottle_shoulder_height  from there up to the bottom of the neck     (25)

Which way errors are safe: if the real shoulder is LOWER than modelled,
the bottle just floats up a few more millimetres before it stops. If it
is HIGHER, the lid cannot seat on the rim and the lugs will not engage.
So when unsure, round the heights up or raise lift_margin (default 10).
If the shoulder turns out to be below the rim, the .scad automatically
drops the tube and makes a flat lid instead.

hole_diameter (70) must be bigger than the threads and smaller than the
body. If you want to lock the lid with the cap on, it must also be bigger
than the cap; a bigger hole just moves the contact lower on the shoulder
and the .scad recomputes the height.

With the defaults the plate sits 54 mm above the rim and the bottle
floats up 10 to 12 mm before the shoulder stops against it.

USING IT
--------
1. Bottle into the body, empty and capped (or with its cap off).
2. Fill the body about 3/4 with water.
3. Lower the lid over the bottle with the three index grooves on the
   skirt over the three raised ribs on the body, so the notches drop
   over the lugs.
4. Press the lid down onto the rim and twist CLOCKWISE (seen from above)
   about 25 degrees until it stops.
5. Top up water through the plate openings. Do not fill to the rim.
6. To release: twist counter-clockwise and lift.

No-print alternative: the empty bottle has roughly 0.9 kg of net lift in
this body, so about 1 kg of anything dense inside it (rice, coins, bolts)
also keeps it down. Water inside works too, but it freezes with the rest.

PRINTING
--------
container-body-156x180mm.stl  base on the bed, opening up. No supports;
                              the lug undersides are 45 degree ramps.
container-lid-chimney.stl     already flipped: flat plate on the bed,
                              skirt at the top. No supports; every
                              overhang is a 45 degree face except a 6 mm
                              bridge at the top of each window.
ice-sleeve-container-both-parts.3mf
                              both parts in one file, in millimetres,
                              already oriented. Same geometry as the STLs.

Test slice (PrusaSlicer 2.7.2, 0.4 mm nozzle, 0.2 mm layers, 3 walls,
15 % infill, no supports): both parts slice with no stability or overhang
warnings. Filament at PETG density: body 307 g, lid 135 g.

PRINTING ON A BAMBU LAB P1S
---------------------------
These are model files, not pre-sliced files. Bambu Studio has to slice
them, because the sliced file bakes in your filament and build plate.

1. In Bambu Studio choose printer "Bambu Lab P1S 0.4 nozzle", your plate
   type, and your filament (PETG or PCTG).
2. File > Import > 3MF/STL and pick ice-sleeve-container-both-parts.3mf.
   If asked, load it as geometry. Do not let it re-orient the parts.
3. Press A (Arrange all). The two parts do not fit one plate, so the lid
   goes onto a second plate.
4. Process: 0.20 mm Standard. Set Wall loops to 3. Leave supports OFF.
   For a stronger body, lower outer and inner wall speed to 60-100 mm/s.
5. Slice all, then print plate 1 and plate 2 as two jobs.
The two STL files work the same way if you prefer one part per project.

Clearances are 0.4 mm radial (skirt to body, lug to slot). If the lid is
too tight raise fit_clearance to 0.5; if sloppy, lower it to 0.3. PETG is
a better choice than PLA for parts that live in a freezer with ice.

THINGS TO BE AWARE OF
---------------------
Ice expands about 9 % and freezes from the outside in; a rigid printed
cylinder full of water can crack, and the wider body holds more than
twice the water of the first one. The open plate and the empty bottle in
the middle both help, but nothing here has been freeze-tested. Do not
fill to the rim. If the body cracks, raise wall_thickness to 3.2. Running warm water over the outside of the body releases
the ice block afterwards.

FILES
-----
container-draft.scad            editable parametric OpenSCAD source
container-body-156x180mm.stl    body with lugs
container-lid-chimney.stl       lid, print orientation
ice-sleeve-container-both-parts.3mf  both parts in one file for the slicer
preview-*.png                   renders: assembly with bottle, cutaway, lid

Both STLs were checked as single closed watertight meshes with consistent
outward normals. CSG checks of the locked assembly: no interference
between lid, body and bottle; the lid lifts off freely when unlocked;
the lug ramps bear on the slot floors after 0.6 mm of lift; the bottle's
shoulder meets the plate hole after 12 mm of lift. Digital checks only;
no physical print or freeze was tested.

Regenerate from the .scad:
  openscad -D 'part="body"' -o container-body-156x180mm.stl container-draft.scad
  openscad -D 'part="lid"'  -o container-lid-chimney.stl    container-draft.scad
