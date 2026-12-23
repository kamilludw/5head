# num-raytrace

A small ray tracer: spheres over a chequered floor, two lights, shadows and reflections. A vector is a small immutable object, and every operation on vectors returns a new one. The only function needed is `sqrt`.

- One iteration builds a scene from `Rng(i)` and renders 256 x 192 pixels.
- Scene: the camera at `(float() * 4 - 2, 2.5, -9)`. 40 spheres; each draws radius (`0.3 + float() * 0.9`), centre (`x = float() * 16 - 8`, `y = radius + float() * 2`, `z = float() * 16 - 4`), red, green and blue (each `0.2 + float() * 0.8`) and whether it is a mirror (`below(3) == 0`: reflects 0.7, otherwise 0.1). Two lights; each draws its position (`x = float() * 20 - 10`, `y = 6 + float() * 6`, `z = float() * 10 - 10`) and brightness (`0.4 + float() * 0.3`).
- The ray through the middle of pixel `(column, row)` goes in the direction `((2 (column + 0.5) / 256 - 1) * 0.8, (1 - 2 (row + 0.5) / 192) * 0.6 - 0.15, 1)`, made one long.
- Sphere: with `m = origin - centre`, `b = m · direction`, `c = m · m - radius²`: nothing if `b² - c < 0`, else the first of `-b - sqrt(b² - c)` and `-b + sqrt(b² - c)` that is more than 1e-6. Floor: `y = 0`, seen from above only; its squares have sides of 1, light if `floor(x) + floor(z)` is even. A ray meets the nearest thing less than 1000 away; at equal distances the first sphere, then the floor.
- Colour of a point: its own colour times `0.1 + the sum of brightness * (normal · to light)`, plus white `brightness * (reflected direction · to light)^32`, over the lights that are in front of the surface with no sphere between. Then, up to 3 reflections deep, a share of it is replaced with what the reflected ray sees. A ray that meets nothing sees the sky, a mix of two colours by the height of its direction.
- A channel becomes `floor(sqrt(min(1, value)) * 255 + 0.5)`.

Hash: every pixel as `red << 16 | green << 8 | blue`, row by row, then the sum of all colours before rounding, as three doubles.
