module By_name = Hashtbl.Make (String)
module By_id = Hashtbl.Make (Int)

let creatives = 2000
let creatives_per_campaign = 10
let rotation_length = 12

(** How far a play may be from its booking, in seconds. *)
let tolerance = 90

let latest = 1800

type booking = { id : int; screen : string; creative : int; at : int; price_cents : int }
type proof = { id : int; screen : string; creative : int; at : int; received_at : int }

(** What one screen booked and what it proved, in order of time. *)
type day = { bookings : booking array; proofs : proof array }

type screen_report = {
  mutable matched : int;
  mutable late : int;
  mutable billed_cents : int;
  mutable drift : int;  (** summed over the matched plays *)
  missing : booking Dynarray.t;
  extra : proof Dynarray.t;
}

type campaign_report = {
  mutable matched : int;
  mutable late : int;
  mutable missing : int;
  mutable booked_cents : int;
  mutable billed_cents : int;
}

(* --- Matching *)

let by_time (a : proof) (b : proof) = match Int.compare a.at b.at with 0 -> Int.compare a.id b.id | order -> order

(** Days by screen code. *)
let group_by_screen bookings proofs as_of =
  let days = By_name.create 256 in
  let day_of screen =
    match By_name.find_opt days screen with
    | Some day -> day
    | None ->
        let day = (Dynarray.create (), Dynarray.create ()) in
        By_name.replace days screen day;
        day
  in
  Array.to_seq bookings
  |> Seq.take_while (fun (booking : booking) -> booking.at <= as_of)
  |> Seq.iter (fun (booking : booking) -> Dynarray.add_last (fst (day_of booking.screen)) booking);
  Array.to_seq proofs
  |> Seq.take_while (fun proof -> proof.received_at <= as_of)
  |> Seq.iter (fun proof -> Dynarray.add_last (snd (day_of proof.screen)) proof);
  let finish (screen, (bookings, proofs)) =
    let proofs = Dynarray.to_array proofs in
    Array.stable_sort by_time proofs;
    (screen, { bookings = Dynarray.to_array bookings; proofs })
  in
  List.map finish (List.of_seq (By_name.to_seq days))

(** The proof each booking claims, and which proofs are taken. *)
type claims = { claimed : proof option array; taken : bool array }

(** Every booking still without a proof takes the first free one played [least] to [most] seconds after its time. *)
let claim { claimed; taken } { bookings; proofs } ~least ~most =
  let count = Array.length proofs in
  let rec first_from p time = if p < count && proofs.(p).at < time then first_from (p + 1) time else p in
  let rec take n (booking : booking) p =
    if p < count && proofs.(p).at <= booking.at + most then
      if (not taken.(p)) && proofs.(p).creative = booking.creative then (
        taken.(p) <- true;
        claimed.(n) <- Some proofs.(p))
      else take n booking (p + 1)
  in
  let from = ref 0 in
  Array.iteri
    (fun n (booking : booking) ->
      from := first_from !from (booking.at + least);
      if Option.is_none claimed.(n) then take n booking !from)
    bookings

let campaign_of campaigns creative =
  let id = creative / creatives_per_campaign in
  match By_id.find_opt campaigns id with
  | Some campaign -> campaign
  | None ->
      let campaign = { matched = 0; late = 0; missing = 0; booked_cents = 0; billed_cents = 0 } in
      By_id.replace campaigns id campaign;
      campaign

let reconcile campaigns day =
  let claims = { claimed = Array.map (fun _ -> None) day.bookings; taken = Array.map (fun _ -> false) day.proofs } in
  claim claims day ~least:(-tolerance) ~most:tolerance;
  claim claims day ~least:(tolerance + 1) ~most:latest;
  let report : screen_report =
    { matched = 0; late = 0; billed_cents = 0; drift = 0; missing = Dynarray.create (); extra = Dynarray.create () }
  in
  let bill (campaign : campaign_report) cents =
    campaign.billed_cents <- campaign.billed_cents + cents;
    report.billed_cents <- report.billed_cents + cents
  in
  let settle (booking : booking) claimed =
    let campaign = campaign_of campaigns booking.creative in
    campaign.booked_cents <- campaign.booked_cents + booking.price_cents;
    match claimed with
    | None ->
        campaign.missing <- campaign.missing + 1;
        Dynarray.add_last report.missing booking
    | Some (proof : proof) when proof.at - booking.at > tolerance ->
        campaign.late <- campaign.late + 1;
        report.late <- report.late + 1;
        bill campaign (booking.price_cents / 2)
    | Some proof ->
        campaign.matched <- campaign.matched + 1;
        report.matched <- report.matched + 1;
        report.drift <- report.drift + proof.at - booking.at;
        bill campaign booking.price_cents
  in
  Array.iter2 settle day.bookings claims.claimed;
  Array.iter2 (fun proof taken -> if not taken then Dynarray.add_last report.extra proof) day.proofs claims.taken;
  report

(* --- Setup *)

type player = { clock_error : int; sends_batches : bool; rotation : int array }

let draw_player rng =
  let clock_error = if Rng.below rng 10 = 0 then Rng.below rng 121 - 60 else 0 in
  let sends_batches = Rng.below rng 20 = 0 in
  let rotation = Array.init rotation_length (fun _ -> Rng.below rng creatives) in
  { clock_error; sends_batches; rotation }

let pick rng options = options.(Rng.below rng (Array.length options))

(** When a booking for [at] really plays, if it does. *)
let draw_play rng at =
  let fate = Rng.below rng 100 in
  if fate < 4 then None
  else if fate < 9 then Some (at + tolerance + 1 + Rng.below rng 2700)
  else Some (at + Rng.below rng 61 - 20)

(** Adds a day of one screen. *)
let simulate rng bookings proofs (screen : Pool.screen) =
  let player = draw_player rng in
  let prove creative played_at =
    let delay = Rng.below rng (if player.sends_batches then 14_400 else 120) in
    Dynarray.add_last proofs
      {
        id = Dynarray.length proofs + 1;
        screen = screen.code;
        creative;
        at = played_at + player.clock_error;
        received_at = played_at + delay;
      }
  in
  let rec book at =
    if at < screen.close_hour * 3600 then (
      let creative = pick rng player.rotation in
      let seconds = pick rng [| 10; 15; 20; 30 |] in
      let price_cents = 20 + Rng.below rng 180 in
      Dynarray.add_last bookings { id = Dynarray.length bookings + 1; screen = screen.code; creative; at; price_cents };
      Option.iter
        (fun played_at ->
          prove creative played_at;
          if Rng.below rng 100 = 0 then prove creative played_at)
        (draw_play rng at);
      if Rng.below rng 60 = 0 then (
        let unbooked = pick rng player.rotation in
        let played_at = at + Rng.below rng 60 in
        prove unbooked played_at);
      book (at + seconds + Rng.below rng 60))
  in
  book ((screen.open_hour * 3600) + Rng.below rng 30)

let make_day () =
  let rng = Rng.create 77 in
  let bookings = Dynarray.create () in
  let proofs = Dynarray.create () in
  Array.iter (simulate rng bookings proofs) (Pool.make 250 12);
  let by_booked (a : booking) (b : booking) = match Int.compare a.at b.at with 0 -> Int.compare a.id b.id | order -> order in
  let by_received a b = match Int.compare a.received_at b.received_at with 0 -> Int.compare a.id b.id | order -> order in
  let bookings = Dynarray.to_array bookings in
  let proofs = Dynarray.to_array proofs in
  Array.stable_sort by_booked bookings;
  Array.stable_sort by_received proofs;
  (bookings, proofs)

(* --- Hashing *)

let hash_screen hash code { matched; late; billed_cents; drift; missing; extra } =
  Hash.add_string hash code;
  List.iter (Hash.add hash) [ matched; late; Dynarray.length missing; Dynarray.length extra; billed_cents ];
  Hash.add_float hash (if matched = 0 then 0. else Float.of_int drift /. Float.of_int matched);
  Dynarray.iter (fun (booking : booking) -> Hash.add hash booking.id) missing;
  Dynarray.iter (fun (proof : proof) -> Hash.add hash proof.id) extra

let hash_campaign hash (id, { matched; late; missing; booked_cents; billed_cents }) =
  List.iter (Hash.add hash) [ id; matched; late; missing; booked_cents; billed_cents ]

let () =
  let bookings, proofs = make_day () in
  Bench.run (fun i ->
      let as_of = 36_000 + Rng.below (Rng.create i) 57_600 in
      let hash = Hash.create () in
      let campaigns = By_id.create 256 in
      group_by_screen bookings proofs as_of
      |> List.sort (fun (a, _) (b, _) -> String.compare a b)
      |> List.iter (fun (code, day) -> hash_screen hash code (reconcile campaigns day));
      List.of_seq (By_id.to_seq campaigns)
      |> List.sort (fun (a, _) (b, _) -> Int.compare a b)
      |> List.iter (hash_campaign hash);
      Hash.value hash)
