let chain_count = 500
let prices = 2000

(** From a price to a price, in cents. *)
type rule = float -> float

let scale factor : rule = fun price -> price *. factor
let add amount : rule = fun price -> price +. amount
let clamp low high : rule = fun price -> Float.min (Float.max price low) high
let round_to step : rule = fun price -> Float.floor ((price /. step) +. 0.5) *. step
let when_ threshold ~(above : rule) ~(below : rule) : rule = fun price -> if price >= threshold then above price else below price

let every_nth n (rule : rule) : rule =
  let calls = ref 0 in
  fun price ->
    incr calls;
    if !calls mod n = 0 then rule price else price

type running_mean = { mutable count : float; mutable mean : float }

(** Pulls each price towards the mean of all it has seen. *)
let towards_mean weight : rule =
  let seen = { count = 0.; mean = 0. } in
  fun price ->
    seen.count <- seen.count +. 1.;
    seen.mean <- seen.mean +. ((price -. seen.mean) /. seen.count);
    let pull = (seen.mean -. price) *. weight in
    price +. pull

let compose (first : rule) (second : rule) : rule = fun price -> second (first price)

(** A number from [low] up to [low +. spread]. *)
let draw_between rng low spread =
  let offset = Rng.float rng *. spread in
  low +. offset

let draw_simple_rule rng =
  match Rng.below rng 4 with
  | 0 -> scale (draw_between rng 0.8 0.4)
  | 1 -> add ((Rng.float rng -. 0.4) *. 200.)
  | 2 ->
      let low = draw_between rng 50. 400. in
      clamp low (draw_between rng (low +. 200.) 1500.)
  | _ -> round_to (Float.of_int (5 * (1 + Rng.below rng 10)))

let draw_rule rng =
  match Rng.below rng 8 with
  | 4 | 5 ->
      let threshold = draw_between rng 200. 1200. in
      let above = draw_simple_rule rng in
      let below = draw_simple_rule rng in
      when_ threshold ~above ~below
  | 6 ->
      let n = 2 + Rng.below rng 9 in
      every_nth n (draw_simple_rule rng)
  | 7 -> towards_mean (Rng.float rng *. 0.5)
  | _ -> draw_simple_rule rng

let draw_chain rng =
  let length = 3 + Rng.below rng 6 in
  let rec extend chain left = if left = 0 then chain else extend (compose chain (draw_rule rng)) (left - 1) in
  extend (draw_rule rng) (length - 1)

let () =
  Bench.run (fun i ->
      let rng = Rng.create i in
      let chains = Array.init chain_count (fun _ -> draw_chain rng) in
      let totals = Array.make chain_count 0. in
      for _ = 1 to prices do
        let price = draw_between rng 50. 1950. in
        Array.iteri (fun c chain -> totals.(c) <- totals.(c) +. chain price) chains
      done;
      let hash = Hash.create () in
      Array.iter (Hash.add_float hash) totals;
      Hash.value hash)
