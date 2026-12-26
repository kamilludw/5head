let slots_per_hour = 360
let flight_days = 28

(** Per cent of an hour that may be sold; the rest is for house content. *)
let max_sold = 95

(** Limits what a campaign held back by separation rules can catch up on. *)
let max_credit = 300

(** Slots between two plays of one category. *)
let category_gap = 4

let house = 0
let house_creatives = 8

(** Bits for the hours from [from] until [until]. *)
let hours from until = ((1 lsl (until - from)) - 1) lsl from

let has_bit bits n = (bits lsr n) land 1 = 1

(** Bit 0 is Monday. *)
let week_patterns = [| 0b111_1111; 0b111_1111; 0b001_1111; 0b110_0000 |]

let dayparts = [| hours 0 24; hours 6 10; hours 11 14; hours 16 20; hours 7 10 lor hours 16 19; hours 20 24 |]

type campaign = {
  id : int;
  category : int;
  countries : string array;
  avoided_venue : string;
  first_day : int;
  last_day : int;
  weekdays : int;
  hours : int;  (** bit [h] is the hour from [h]:00 *)
  share : int;
  spot_slots : int;
  gap : int;
  creatives : int;
}

type booking = {
  campaign : campaign;
  mutable credit : int;
  mutable ready_at : int;  (** first slot at which it may play again *)
  mutable plays : int;
}

type play = { slot : int; campaign_id : int; creative : int }

let pick rng options = options.(Rng.below rng (Array.length options))

let draw_campaign rng id =
  let category = Rng.below rng Pool.category_count in
  let countries = Array.init 3 (fun _ -> pick rng Pool.countries) in
  let avoided_venue = pick rng Pool.venues in
  let first_day = Rng.below rng flight_days in
  let last_day = first_day + 6 + Rng.below rng flight_days in
  let weekdays = pick rng week_patterns in
  let hours = pick rng dayparts in
  let share = 4 + Rng.below rng 14 in
  let spot_slots = 1 + Rng.below rng 3 in
  let gap = 2 + Rng.below rng 8 in
  let creatives = 1 + Rng.below rng 4 in
  { id; category; countries; avoided_venue; first_day; last_day; weekdays; hours; share; spot_slots; gap; creatives }

let may_run campaign (screen : Pool.screen) day =
  Array.exists (String.equal screen.country) campaign.countries
  && (not (String.equal campaign.avoided_venue screen.venue))
  && (not (has_bit screen.blocked_categories campaign.category))
  && campaign.first_day <= day && day <= campaign.last_day
  && has_bit campaign.weekdays (day mod 7)

let open_hours campaign (screen : Pool.screen) = campaign.hours land hours screen.open_hour screen.close_hour

let book campaigns screen day =
  let sold = Array.make 24 0 in
  let try_booking campaign =
    let active = open_hours campaign screen in
    let rec has_room hour =
      hour = 24 || (((not (has_bit active hour)) || sold.(hour) + campaign.share <= max_sold) && has_room (hour + 1))
    in
    if active <> 0 && may_run campaign screen day && has_room 0 then (
      Array.iteri (fun hour share -> if has_bit active hour then sold.(hour) <- share + campaign.share) sold;
      Some { campaign; credit = 0; ready_at = 0; plays = 0 })
    else None
  in
  List.filter_map try_booking campaigns

(** Of the bookings that may play now, the one with the highest credit. *)
let next_due active slot until category_ready_at =
  let better best booking =
    let { category; spot_slots; _ } = booking.campaign in
    let leads = match best with None -> booking.credit >= 0 | Some leader -> booking.credit > leader.credit in
    if leads && slot + spot_slots <= until && slot >= booking.ready_at && slot >= category_ready_at.(category) then
      Some booking
    else best
  in
  List.fold_left better None active

let build_playlist (screen : Pool.screen) bookings =
  let playlist = Dynarray.create () in
  let category_ready_at = Array.make Pool.category_count 0 in
  let house_plays = ref 0 in
  let earn length booking = booking.credit <- Int.min (booking.credit + (booking.campaign.share * length)) max_credit in
  (* Fills a slot, or several, and returns the next. *)
  let play_next active slot until =
    match next_due active slot until category_ready_at with
    | None ->
        List.iter (earn 1) active;
        Dynarray.add_last playlist { slot; campaign_id = house; creative = !house_plays mod house_creatives };
        incr house_plays;
        slot + 1
    | Some booking ->
        let { id; category; spot_slots; gap; creatives; _ } = booking.campaign in
        List.iter (earn spot_slots) active;
        Dynarray.add_last playlist { slot; campaign_id = id; creative = booking.plays mod creatives };
        let next = slot + spot_slots in
        booking.plays <- booking.plays + 1;
        booking.credit <- booking.credit - (100 * spot_slots);
        booking.ready_at <- next + gap;
        category_ready_at.(category) <- next + category_gap;
        next
  in
  for hour = screen.open_hour to screen.close_hour - 1 do
    let active = List.filter (fun booking -> has_bit booking.campaign.hours hour) bookings in
    let until = (hour + 1) * slots_per_hour in
    let rec fill slot = if slot < until then fill (play_next active slot until) in
    fill (hour * slots_per_hour)
  done;
  playlist

let () =
  let pool = Pool.make 3_000 2 in
  let campaign_rng = Rng.create 11 in
  let campaigns = List.init 400 (fun n -> draw_campaign campaign_rng (n + 1)) in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      let day = 14 + Rng.below rng 14 in
      let sold_hundredths = Array.make (List.length campaigns + 1) 0 in
      let played_slots = Array.make (List.length campaigns + 1) 0 in
      for _ = 1 to 150 do
        let screen = pick rng pool in
        let bookings = book campaigns screen day in
        Dynarray.iter
          (fun { slot; campaign_id; creative } -> List.iter (Hash.add hash) [ slot; campaign_id; creative ])
          (build_playlist screen bookings);
        List.iter
          (fun { campaign = { id; share; spot_slots; _ } as campaign; plays; _ } ->
            let hours = Int.popcount (open_hours campaign screen) in
            sold_hundredths.(id) <- sold_hundredths.(id) + (share * hours * slots_per_hour);
            played_slots.(id) <- played_slots.(id) + (plays * spot_slots))
          bookings
      done;
      List.iter
        (fun { id; _ } ->
          Hash.add hash sold_hundredths.(id);
          Hash.add hash played_slots.(id))
        campaigns;
      Hash.value hash)
