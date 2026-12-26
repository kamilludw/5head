let body_count = 300
let steps = 80
let dt = 0.001
let softening = 0.01

type body = {
  mutable x : float;
  mutable y : float;
  mutable z : float;
  mutable vx : float;
  mutable vy : float;
  mutable vz : float;
  mass : float;
}

(* [ocamlopt] fuses a product with the sum it is part of, unless the product has a name. *)

let draw_body rng =
  let draw_place () =
    let place = Rng.float rng *. 20. in
    place -. 10.
  in
  let x = draw_place () in
  let y = draw_place () in
  let z = draw_place () in
  let vx = Rng.float rng -. 0.5 in
  let vy = Rng.float rng -. 0.5 in
  let vz = Rng.float rng -. 0.5 in
  let mass = 0.1 +. Rng.float rng in
  { x; y; z; vx; vy; vz; mass }

let make_bodies rng =
  let bodies = Array.init body_count (fun _ -> draw_body rng) in
  let momentum velocity_of =
    Array.fold_left
      (fun sum body ->
        let own = velocity_of body *. body.mass in
        sum +. own)
      0. bodies
  in
  let px = momentum (fun body -> body.vx) in
  let py = momentum (fun body -> body.vy) in
  let pz = momentum (fun body -> body.vz) in
  let first = bodies.(0) in
  first.vx <- first.vx -. (px /. first.mass);
  first.vy <- first.vy -. (py /. first.mass);
  first.vz <- first.vz -. (pz /. first.mass);
  bodies

let attract a b =
  let dx = a.x -. b.x in
  let dy = a.y -. b.y in
  let dz = a.z -. b.z in
  let dx2 = dx *. dx in
  let dy2 = dy *. dy in
  let dz2 = dz *. dz in
  let d2 = dx2 +. dy2 +. dz2 +. softening in
  let pull = dt /. (d2 *. Float.sqrt d2) in
  let ax = dx *. b.mass *. pull in
  let ay = dy *. b.mass *. pull in
  let az = dz *. b.mass *. pull in
  let bx = dx *. a.mass *. pull in
  let by = dy *. a.mass *. pull in
  let bz = dz *. a.mass *. pull in
  a.vx <- a.vx -. ax;
  a.vy <- a.vy -. ay;
  a.vz <- a.vz -. az;
  b.vx <- b.vx +. bx;
  b.vy <- b.vy +. by;
  b.vz <- b.vz +. bz

let move body =
  let x = dt *. body.vx in
  let y = dt *. body.vy in
  let z = dt *. body.vz in
  body.x <- body.x +. x;
  body.y <- body.y +. y;
  body.z <- body.z +. z

let advance bodies =
  for i = 0 to body_count - 1 do
    let a = bodies.(i) in
    for j = i + 1 to body_count - 1 do
      attract a bodies.(j)
    done
  done;
  Array.iter move bodies

let energy bodies =
  let sum = ref 0. in
  for i = 0 to body_count - 1 do
    let a = bodies.(i) in
    let vx2 = a.vx *. a.vx in
    let vy2 = a.vy *. a.vy in
    let vz2 = a.vz *. a.vz in
    let kinetic = 0.5 *. a.mass *. (vx2 +. vy2 +. vz2) in
    sum := !sum +. kinetic;
    for j = i + 1 to body_count - 1 do
      let b = bodies.(j) in
      let dx = a.x -. b.x in
      let dy = a.y -. b.y in
      let dz = a.z -. b.z in
      let dx2 = dx *. dx in
      let dy2 = dy *. dy in
      let dz2 = dz *. dz in
      sum := !sum -. (a.mass *. b.mass /. Float.sqrt (dx2 +. dy2 +. dz2 +. softening))
    done
  done;
  !sum

let () =
  Bench.run (fun i ->
      let bodies = make_bodies (Rng.create i) in
      let hash = Hash.create () in
      Hash.add_float hash (energy bodies);
      for _ = 1 to steps do
        advance bodies
      done;
      Hash.add_float hash (energy bodies);
      Array.iter
        (fun body ->
          Hash.add_float hash body.x;
          Hash.add_float hash body.y;
          Hash.add_float hash body.z)
        bodies;
      Hash.value hash)
