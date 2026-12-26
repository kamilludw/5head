let width = 256
let height = 192

(** The direction of the ray through the middle of a pixel. *)
let direction_of column row =
  let across = 2. *. (Float.of_int column +. 0.5) /. Float.of_int width in
  let down = 2. *. (Float.of_int row +. 0.5) /. Float.of_int height in
  let rise = (1. -. down) *. 0.6 in
  Vector.make ((across -. 1.) *. 0.8) (rise -. 0.15) 1.

let to_byte channel =
  let level = Float.sqrt (Float.min 1. channel) *. 255. in
  Float.to_int (Float.floor (level +. 0.5))

let () =
  Bench.run (fun i ->
      let scene = Scene.draw (Rng.create i) in
      let hash = Hash.create () in
      let total = ref (Vector.make 0. 0. 0.) in
      for row = 0 to height - 1 do
        for column = 0 to width - 1 do
          let colour = Scene.look scene (direction_of column row) in
          total := Vector.(!total + colour);
          Hash.add hash ((to_byte colour.x lsl 16) lor (to_byte colour.y lsl 8) lor to_byte colour.z)
        done
      done;
      List.iter (Hash.add_float hash) [ !total.x; !total.y; !total.z ];
      Hash.value hash)
