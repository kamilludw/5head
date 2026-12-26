let sphere_count = 40
let light_count = 2
let max_reflections = 3
let near = 1e-6
let far = 1000.
let ambient = 0.1

type ray = { origin : Vector.t; direction : Vector.t }
type material = { colour : Vector.t; reflects : float }
type sphere = { centre : Vector.t; radius : float; material : material }
type light = { position : Vector.t; brightness : float }
type t = { camera : Vector.t; spheres : sphere array; lights : light list }
type hit = { point : Vector.t; normal : Vector.t; surface : material }

let up = Vector.make 0. 1. 0.
let white = Vector.make 1. 1. 1.
let horizon = Vector.make 0.8 0.85 0.9
let zenith = Vector.make 0.25 0.45 0.8
let light_square = { colour = Vector.make 0.9 0.9 0.85; reflects = 0.2 }
let dark_square = { colour = Vector.make 0.15 0.2 0.25; reflects = 0.2 }

(** From [low] to before [low + size]. *)
let draw_between rng low size =
  let offset = Rng.float rng *. size in
  low +. offset

let draw_sphere rng =
  let radius = draw_between rng 0.3 0.9 in
  let x = draw_between rng (-8.) 16. in
  let y = draw_between rng radius 2. in
  let z = draw_between rng (-4.) 16. in
  let red = draw_between rng 0.2 0.8 in
  let green = draw_between rng 0.2 0.8 in
  let blue = draw_between rng 0.2 0.8 in
  let reflects = if Rng.below rng 3 = 0 then 0.7 else 0.1 in
  { centre = Vector.make x y z; radius; material = { colour = Vector.make red green blue; reflects } }

let draw_light rng =
  let x = draw_between rng (-10.) 20. in
  let y = draw_between rng 6. 6. in
  let z = draw_between rng (-10.) 10. in
  let brightness = draw_between rng 0.4 0.3 in
  { position = Vector.make x y z; brightness }

let draw rng =
  let camera = Vector.make (draw_between rng (-2.) 4.) 2.5 (-9.) in
  let spheres = Array.init sphere_count (fun _ -> draw_sphere rng) in
  let lights = List.init light_count (fun _ -> draw_light rng) in
  { camera; spheres; lights }

let point_at ray distance = Vector.(ray.origin + (ray.direction * distance))

(** Infinity if the ray misses. *)
let distance_to_sphere ray sphere =
  let from_centre = Vector.(ray.origin - sphere.centre) in
  let b = Vector.dot from_centre ray.direction in
  let radius2 = sphere.radius *. sphere.radius in
  let c = Vector.dot from_centre from_centre -. radius2 in
  let b2 = b *. b in
  let discriminant = b2 -. c in
  if discriminant < 0. then Float.infinity
  else
    let root = Float.sqrt discriminant in
    if -.b -. root > near then -.b -. root else if -.b +. root > near then -.b +. root else Float.infinity

let distance_to_floor ray =
  if ray.direction.y >= 0. then Float.infinity
  else
    let distance = -.ray.origin.y /. ray.direction.y in
    if distance > near then distance else Float.infinity

let hit_floor ray distance =
  let point = point_at ray distance in
  let square = Float.to_int (Float.floor point.x +. Float.floor point.z) in
  { point; normal = up; surface = (if square land 1 = 0 then light_square else dark_square) }

let hit_sphere ray distance sphere =
  let point = point_at ray distance in
  { point; normal = Vector.(unit (point - sphere.centre)); surface = sphere.material }

let find_hit scene ray =
  let nearest = ref far in
  let found = ref None in
  for n = 0 to Array.length scene.spheres - 1 do
    let distance = distance_to_sphere ray scene.spheres.(n) in
    if distance < !nearest then (
      nearest := distance;
      found := Some scene.spheres.(n))
  done;
  let to_floor = distance_to_floor ray in
  if to_floor < !nearest then Some (hit_floor ray to_floor) else Option.map (hit_sphere ray !nearest) !found

(** The light that falls on the point and comes back to the eye without reflections. *)
let shade scene hit reflected =
  let add_light (diffuse, highlight) light =
    let to_light = Vector.(light.position - hit.point) in
    let distance = Vector.length to_light in
    let direction = Vector.(to_light * (1. /. distance)) in
    let facing = Vector.dot hit.normal direction in
    let shadow_ray = { origin = hit.point; direction } in
    if facing <= 0. || Array.exists (fun sphere -> distance_to_sphere shadow_ray sphere < distance) scene.spheres then
      (diffuse, highlight)
    else
      let shine = ref (Float.max 0. (Vector.dot reflected direction)) in
      for _ = 1 to 5 do
        shine := !shine *. !shine
      done;
      let more_diffuse = light.brightness *. facing in
      let more_highlight = light.brightness *. !shine in
      (diffuse +. more_diffuse, highlight +. more_highlight)
  in
  let diffuse, highlight = List.fold_left add_light (ambient, 0.) scene.lights in
  Vector.((hit.surface.colour * diffuse) + (white * highlight))

let sky_colour direction =
  let height = Float.max 0. direction.Vector.y in
  Vector.((horizon * (1. -. height)) + (zenith * height))

let rec trace scene ray reflections =
  match find_hit scene ray with
  | None -> sky_colour ray.direction
  | Some hit ->
      let into_surface = 2. *. Vector.dot ray.direction hit.normal in
      let reflected = Vector.(ray.direction - (hit.normal * into_surface)) in
      let own = shade scene hit reflected in
      if reflections = 0 then own
      else
        let seen = trace scene { origin = hit.point; direction = reflected } (reflections - 1) in
        let share = hit.surface.reflects in
        Vector.((own * (1. -. share)) + (seen * share))

(** What the camera sees in this direction. *)
let look scene direction = trace scene { origin = scene.camera; direction = Vector.unit direction } max_reflections
