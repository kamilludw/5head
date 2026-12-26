let shape_count = 300_000
let drift_count = 64
let samples = 200_000
let world = 4000.
let window_size = 2000.
let kinds = 8

let draw_size rng =
  let extra = Rng.float rng *. 36. in
  4. +. extra

let draw_corner rng (centre : Shape.point) turn : Shape.point =
  let angle = turn *. 2. *. Maths.pi in
  let distance = draw_size rng in
  let dx = distance *. Maths.cos angle in
  let dy = distance *. Maths.sin angle in
  { x = centre.x +. dx; y = centre.y +. dy }

let draw_shape rng : Shape.shape =
  let kind = Rng.below rng kinds in
  let x = Rng.float rng *. world in
  let y = Rng.float rng *. world in
  let at : Shape.point = { x; y } in
  match kind with
  | 0 ->
      let width = draw_size rng in
      let height = draw_size rng in
      new Shape.rectangle at width height
  | 1 -> new Shape.circle at (draw_size rng)
  | 2 ->
      let radius_x = draw_size rng in
      let radius_y = draw_size rng in
      new Shape.ellipse at radius_x radius_y
  | 3 ->
      let s1 = draw_size rng in
      let s2 = draw_size rng in
      let s3 = draw_size rng in
      let s4 = draw_size rng in
      new Shape.triangle at { x = x +. s1; y = y +. s2 } { x = x -. s3; y = y +. s4 }
  | 4 ->
      let outer = draw_size rng in
      new Shape.ring at outer (outer *. Rng.float rng)
  | 5 ->
      let along_x = draw_size rng in
      let along_y = draw_size rng in
      new Shape.capsule at { x = along_x; y = along_y } (draw_size rng /. 2.)
  | 6 ->
      let width = draw_size rng in
      let height = draw_size rng in
      new Shape.rounded_rectangle at width height (Rng.float rng *. Float.min width height /. 2.)
  | _ ->
      let count = 5 + Rng.below rng 4 in
      new Shape.polygon (Array.init count (fun k -> draw_corner rng at (Float.of_int k /. Float.of_int count)))

let kind_number : Shape.kind -> int = function
  | Rectangle -> 0
  | Circle -> 1
  | Ellipse -> 2
  | Triangle -> 3
  | Ring -> 4
  | Capsule -> 5
  | Rounded_rectangle -> 6
  | Polygon -> 7

let draw_drift rng =
  let dx = (Rng.float rng -. 0.5) *. 8. in
  let dy = (Rng.float rng -. 0.5) *. 8. in
  (dx, dy)

(** From [low] towards [high]. *)
let draw_between rng low high =
  let offset = Rng.float rng *. (high -. low) in
  low +. offset

let () =
  let setup = Rng.create 11 in
  let shapes = Array.init shape_count (fun _ -> draw_shape setup) in
  Bench.run (fun i ->
      let rng = Rng.create i in
      let drifts = Array.init drift_count (fun _ -> draw_drift rng) in
      let min_x = Rng.float rng *. window_size in
      let min_y = Rng.float rng *. window_size in
      let window : Shape.bounds = { min_x; min_y; max_x = min_x +. window_size; max_y = min_y +. window_size } in
      let counts = Array.make kinds 0 in
      let areas = Array.make kinds 0. in
      let hits = Array.make kinds 0 in

      Array.iteri
        (fun j (shape : Shape.shape) ->
          let dx, dy = drifts.(j mod drift_count) in
          shape#move_by dx dy;
          if Shape.overlaps shape#bounds window then begin
            let kind = kind_number shape#kind in
            counts.(kind) <- counts.(kind) + 1;
            areas.(kind) <- areas.(kind) +. shape#area
          end)
        shapes;

      for _ = 1 to samples do
        let shape = shapes.(Rng.below rng shape_count) in
        let bounds = shape#bounds in
        let x = draw_between rng bounds.min_x bounds.max_x in
        let y = draw_between rng bounds.min_y bounds.max_y in
        if shape#contains x y then begin
          let kind = kind_number shape#kind in
          hits.(kind) <- hits.(kind) + 1
        end
      done;

      let hash = Hash.create () in
      for kind = 0 to kinds - 1 do
        Hash.add hash counts.(kind);
        Hash.add_float hash areas.(kind);
        Hash.add hash hits.(kind)
      done;
      Hash.value hash)
