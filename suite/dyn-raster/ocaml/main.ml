open Raster

let columns = 1280
let rows = 720
let white = { r = 255; g = 255; b = 255; a = 255 }
let ink = { r = 24; g = 26; b = 38; a = 255 }
let shadow = { r = 0; g = 0; b = 0; a = 150 }
let products = [| "UMBRELLA"; "RAIN COAT"; "BOOTS & CO"; "SUN CREAM"; "THERMOS"; "EARBUDS"; "SCARF"; "LEMONADE" |]

(* Arguments and fields are evaluated in no fixed order, so of several draws each gets a [let] of its own. *)

let draw_colour rng a =
  let r = Rng.below rng 256 in
  let g = Rng.below rng 256 in
  let b = Rng.below rng 256 in
  { r; g; b; a }

let draw_background canvas rng =
  let from = draw_colour rng 255 in
  let upto = draw_colour rng 255 in
  let dx = Rng.below rng 4 in
  let dy = 1 + Rng.below rng 3 in
  fill_gradient canvas from upto dx dy

let draw_circle canvas rng =
  let x = Rng.below rng columns in
  let y = Rng.below rng rows in
  let radius = 20 + Rng.below rng 180 in
  let alpha = 20 + Rng.below rng 60 in
  fill_rect canvas (circle x y radius) (draw_colour rng alpha)

let draw_card canvas rng x =
  let y = 150 + Rng.below rng 30 in
  let card = { x; y; width = 360; height = 420; radius = 8 + Rng.below rng 40 } in
  let accent = draw_colour rng 255 in
  drop_shadow canvas { card with x = x + 8; y = y + 12 } (6 + Rng.below rng 12) shadow;
  fill_rect canvas card { white with a = 225 };
  fill_rect canvas { x = x + 30; y = y + 90; width = 300; height = 160; radius = 16 } accent;
  draw_text canvas (x + 30) (y + 40) 5 products.(Rng.below rng 8) ink;
  let euros = 1 + Rng.below rng 99 in
  let cents = 10 + Rng.below rng 90 in
  draw_text canvas (x + 30) (y + 280) 8 (Printf.sprintf "€%d.%d" euros cents) ink;
  draw_text canvas (x + 30) (y + 365) 3 (Printf.sprintf "ONLY %d LEFT" (1 + Rng.below rng 20)) accent;
  fill_rect canvas (circle (x + 325) (y + 220) 55) { r = 214; g = 30; b = 48; a = 240 };
  draw_text canvas (x + 279) (y + 206) 4 (Printf.sprintf "-%d%%" (10 + Rng.below rng 80)) white

let make_scene rng (screen : Pool.screen) =
  let canvas = make_canvas columns rows in
  draw_background canvas rng;
  for _ = 1 to 16 do
    draw_circle canvas rng
  done;
  let city = String.uppercase_ascii screen.city in
  draw_text canvas 66 46 8 city shadow;
  draw_text canvas 60 40 8 city white;
  for n = 0 to 2 do
    draw_card canvas rng (60 + (n * 400))
  done;
  fill_rect canvas { x = 40; y = 640; width = columns - 80; height = 50; radius = 12 } shadow;
  let { code; open_hour; close_hour; _ } : Pool.screen = screen in
  let name = String.uppercase_ascii screen.name in
  draw_text canvas 60 655 3 (Printf.sprintf "%s - %s - OPEN %d-%d!" name code open_hour close_hour) white;
  canvas

let () =
  let pool = Pool.make 1000 1 in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let screen = pool.(Rng.below rng (Array.length pool)) in
      let image = shrink (make_scene rng screen) 800 450 in
      let lines = scanlines image in
      let hash = Hash.create () in
      Hash.add hash (adler32 lines (1 + (image.columns * 4)));
      Hash.add hash (crc32 lines);
      Hash.value hash)
