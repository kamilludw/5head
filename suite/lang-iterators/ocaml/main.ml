let queries = 400
let audience_size = 4000
let screens = 250
let far = 1_000_000

(* --- The stages that [Seq] lacks *)

let rec range from until () = if from >= until then Seq.Nil else Seq.Cons (from, range (from + 1) until)

let rec chunk size source () =
  let rec gather items count source =
    if count = size then (items, source)
    else match source () with Seq.Nil -> (items, Seq.empty) | Seq.Cons (item, rest) -> gather (item :: items) (count + 1) rest
  in
  match gather [] 0 source with [], _ -> Seq.Nil | items, rest -> Seq.Cons (List.rev items, chunk size rest)

(** A scrambled number. *)
let mix seed n =
  let h = (n lxor seed) * 0x9e3779b1 land 0xffffffff in
  h lxor (h lsr 15)

let roll total n = ((total * 31) + n) land 0xffffffff

let audience_blocks seed first size =
  range first (first + audience_size)
  |> Seq.map (mix seed)
  |> Seq.filter (fun h -> h mod 10 < 7)
  |> Seq.map (fun h -> h mod 1000)
  |> chunk size
  |> Seq.map (List.fold_left ( + ) 0)
  |> Seq.fold_left roll 0

let open_hours seed =
  range 0 screens
  |> Seq.flat_map (fun screen ->
         range (5 + (screen mod 4)) (20 + (screen mod 5)) |> Seq.map (fun hour -> mix seed ((screen * 24) + hour) mod 500))
  |> Seq.filter (fun audience -> audience >= 50)
  |> Seq.fold_left ( + ) 0

let bids_in_window seed first until =
  let times = range 0 far |> Seq.map (fun n -> (n * 50) + (mix seed n mod 50)) |> Seq.take_while (fun time -> time < until) in
  let bids = range first (first + far) |> Seq.map (fun n -> 100 + (mix seed n mod 900)) in
  Seq.zip times bids
  |> Seq.filter (fun (time, bid) -> (time + bid) mod 3 <> 0)
  |> Seq.fold_left (fun total (time, bid) -> roll total (time lxor bid)) 0

let () =
  Bench.run (fun i ->
      let rng = Rng.create i in
      let hash = Hash.create () in
      for _ = 1 to queries do
        let seed = Rng.next rng in
        let first = Rng.below rng 1_000_000 in
        let size = 8 + Rng.below rng 17 in
        let until = 50_000 + Rng.below rng 100_000 in
        Hash.add hash (audience_blocks seed first size);
        Hash.add hash (open_hours seed);
        Hash.add hash (bids_in_window seed first until)
      done;
      Hash.value hash)
