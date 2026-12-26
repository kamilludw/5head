let audience = 200_000
let words = audience / 32
let register_bits = 12
let registers = 1 lsl register_bits

(** The part of a hash that doesn't pick the register. *)
let rank_bits = 32 - register_bits

(** HyperLogLog's bias correction, [0.7213 / (1 + 1.079 / registers)]. *)
let alpha = 0.7211100396160289

let top_frequency = 10

(** Who saw one screen: exactly, as 32-bit words, and as a sketch. *)
type panel = { viewers : int array; sketch : Bytes.t }

(** The murmur3 finaliser. *)
let mix h =
  let h = (h lxor (h lsr 16)) * 0x85ebca6b land 0xffffffff in
  let h = (h lxor (h lsr 13)) * 0xc2b2ae35 land 0xffffffff in
  h lxor (h lsr 16)

(** Raises the register to the rank if it is lower. *)
let raise_register sketch register rank =
  if rank > Bytes.get_uint8 sketch register then Bytes.set_uint8 sketch register rank

let make_panel (screen : Pool.screen) =
  let rng = Rng.create screen.id in
  let viewers = Array.make words 0 in
  let sketch = Bytes.make registers '\000' in
  for _ = 1 to screen.weekly_impressions / 4 do
    let u = Rng.float rng in
    let person = Float.to_int (u *. u *. Float.of_int audience) in
    viewers.(person / 32) <- viewers.(person / 32) lor (1 lsl (person mod 32));
    let hash = mix (person + 1) in
    let rest = hash land ((1 lsl rank_bits) - 1) in
    raise_register sketch (hash lsr rank_bits) (rank_bits - Int.unsigned_bitsize rest + 1)
  done;
  { viewers; sketch }

(** The exact reach after each screen of the plan. *)
let reach_curve plan =
  let union = Array.make words 0 in
  let add { viewers; _ } =
    let reach = ref 0 in
    for w = 0 to words - 1 do
      let seen = union.(w) lor viewers.(w) in
      union.(w) <- seen;
      reach := !reach + Int.popcount seen
    done;
    !reach
  in
  List.map add plan

(** How many people saw the plan once, twice, and so on; the last entry is [top_frequency] or more. *)
let frequencies plan =
  let contacts = Bytes.make audience '\000' in
  let rec count_word first word =
    if word <> 0 then (
      let person = first + Int.trailing_zeros word in
      Bytes.set_uint8 contacts person (Bytes.get_uint8 contacts person + 1);
      count_word first (word land (word - 1)))
  in
  List.iter (fun { viewers; _ } -> Array.iteri (fun w word -> count_word (w * 32) word) viewers) plan;
  let people = Array.make (top_frequency + 1) 0 in
  for person = 0 to audience - 1 do
    let times = Int.min (Bytes.get_uint8 contacts person) top_frequency in
    people.(times) <- people.(times) + 1
  done;
  Array.sub people 1 top_frequency

let inverse_powers = Array.init (rank_bits + 2) (fun rank -> 1. /. Float.of_int (1 lsl rank))

let estimate_reach plan =
  let union = Bytes.make registers '\000' in
  List.iter
    (fun { sketch; _ } ->
      for register = 0 to registers - 1 do
        raise_register union register (Bytes.get_uint8 sketch register)
      done)
    plan;
  let sum = ref 0. in
  let zeros = ref 0 in
  for register = 0 to registers - 1 do
    let rank = Bytes.get_uint8 union register in
    sum := !sum +. inverse_powers.(rank);
    if rank = 0 then incr zeros
  done;
  let m = Float.of_int registers in
  let estimate = alpha *. m *. m /. !sum in
  if estimate <= 2.5 *. m && !zeros > 0 then m *. Maths.ln (m /. Float.of_int !zeros) else estimate

let draw_plan rng panels =
  let size = 6 + Rng.below rng 15 in
  let rec draw chosen =
    if List.length chosen = size then List.rev_map (Array.get panels) chosen
    else
      let screen = Rng.below rng (Array.length panels) in
      draw (if List.exists (Int.equal screen) chosen then chosen else screen :: chosen)
  in
  draw []

let () =
  let panels = Array.map make_panel (Pool.make 400 2) in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to 24 do
        let plan = draw_plan rng panels in
        List.iter (Hash.add hash) (reach_curve plan);
        Array.iter (Hash.add hash) (frequencies plan);
        Hash.add_float hash (estimate_reach plan)
      done;
      Hash.value hash)
