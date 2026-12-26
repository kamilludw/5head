let dimensions = 8
let point_count = 60_000
let centre_count = 24
let cluster_count = 16
let steps = 10

(* Points and centroids are in flat arrays, 8 coordinates each. *)

let make_points () =
  let rng = Rng.create 1 in
  let centres = Array.init (centre_count * dimensions) (fun _ -> Rng.float rng *. 10.) in
  let points = Array.make (point_count * dimensions) 0. in
  for p = 0 to point_count - 1 do
    let centre = Rng.below rng centre_count in
    for d = 0 to dimensions - 1 do
      let a = Rng.float rng in
      let b = Rng.float rng in
      let c = Rng.float rng in
      let noise = (a +. b +. c -. 1.5) *. 2. in
      points.((p * dimensions) + d) <- centres.((centre * dimensions) + d) +. noise
    done
  done;
  points

let choose_start rng points =
  let rec choose count chosen =
    if count = 0 then List.rev chosen
    else
      let p = Rng.below rng point_count in
      if List.exists (Int.equal p) chosen then choose count chosen else choose (count - 1) (p :: chosen)
  in
  Array.concat (List.map (fun p -> Array.sub points (p * dimensions) dimensions) (choose cluster_count []))

let squared_distance (points : float array) p (centroids : float array) c =
  let sum = ref 0. in
  for d = 0 to dimensions - 1 do
    let delta = points.((p * dimensions) + d) -. centroids.((c * dimensions) + d) in
    let square = delta *. delta in
    sum := !sum +. square
  done;
  !sum

(** Updates the cluster of every point; returns the sum of the squared distances and the number of changes. *)
let assign points centroids clusters =
  let total = ref 0. in
  let changes = ref 0 in
  for p = 0 to point_count - 1 do
    let nearest = ref 0 in
    let least = ref Float.infinity in
    for c = 0 to cluster_count - 1 do
      let distance = squared_distance points p centroids c in
      if distance < !least then (
        least := distance;
        nearest := c)
    done;
    total := !total +. !least;
    if clusters.(p) <> !nearest then (
      clusters.(p) <- !nearest;
      incr changes)
  done;
  (!total, !changes)

(** Moves the centroids; returns the number of points in each cluster. *)
let move_centroids (points : float array) clusters centroids =
  let sums = Array.make (cluster_count * dimensions) 0. in
  let counts = Array.make cluster_count 0 in
  for p = 0 to point_count - 1 do
    let c = clusters.(p) in
    counts.(c) <- counts.(c) + 1;
    for d = 0 to dimensions - 1 do
      let at = (c * dimensions) + d in
      sums.(at) <- sums.(at) +. points.((p * dimensions) + d)
    done
  done;
  for c = 0 to cluster_count - 1 do
    if counts.(c) > 0 then
      for at = c * dimensions to ((c + 1) * dimensions) - 1 do
        centroids.(at) <- sums.(at) /. Float.of_int counts.(c)
      done
  done;
  counts

let () =
  let points = make_points () in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let centroids = choose_start (Rng.create i) points in
      let clusters = Array.make point_count 0 in
      let counts = ref [||] in
      for _ = 1 to steps do
        let total, changes = assign points centroids clusters in
        counts := move_centroids points clusters centroids;
        Hash.add_float hash total;
        Hash.add hash changes
      done;
      Array.iter (Hash.add_float hash) centroids;
      Array.iter (Hash.add hash) !counts;
      Array.iter (Hash.add hash) clusters;
      Hash.value hash)
