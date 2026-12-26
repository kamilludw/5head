let campaign_count = 30
let category_count = 6
let market_count = 12
let kind_count = 4
let group_count = market_count * kind_count
let cents_per_unit = 10_000.

(** How often each person sees the network in a week. *)
let frequency = 20.

(** What people outside its home markets are worth to a campaign, against 1 at home. *)
let abroad = 0.25

let crowding_weight = 0.5
let concentration_weight = 0.2
let missing_weight = 6.
let moves = 320_000
let hottest = 30.
let coldest = 0.05

(** [exp] of less than this is as good as never. *)
let hopeless = -30.

type group = {
  market : int;
  people : float;
  impressions_per_unit : float;
  comfortable : int;  (** units that all campaigns can spend before they get in each other's way *)
  category_cap : int;  (** most units per category *)
}

type campaign = {
  category : int;
  budget : int;
  market_limit : int;  (** units it can spend in one market without a penalty *)
  values : float array;  (** value of a thousand people, by group *)
  minimums : int array;  (** least units, by market *)
}

type total = { mutable screens : int; mutable audience : int; mutable floors : int }

let index_of names name = Option.get (Array.find_index (String.equal name) names)

let make_group g { screens; audience; floors } =
  let price = floors / screens in
  let sellable_cents = Float.of_int (audience * price) /. 1000. in
  {
    market = g / kind_count;
    people = Float.of_int audience /. frequency;
    impressions_per_unit = cents_per_unit /. Float.of_int price *. 1000.;
    comfortable = Float.to_int (sellable_cents /. 4. /. cents_per_unit);
    category_cap = Float.to_int (sellable_cents *. 12. /. 100. /. cents_per_unit);
  }

let make_groups pool =
  let totals = Array.init group_count (fun _ -> { screens = 0; audience = 0; floors = 0 }) in
  Array.iter
    (fun (screen : Pool.screen) ->
      let kind = index_of Pool.venues screen.venue mod kind_count in
      let total = totals.((index_of Pool.countries screen.country * kind_count) + kind) in
      total.screens <- total.screens + 1;
      total.audience <- total.audience + screen.weekly_impressions;
      total.floors <- total.floors + screen.floor_cents)
    pool;
  Array.mapi make_group totals

let draw_campaign rng =
  let category = Rng.below rng category_count in
  let budget = 40 + Rng.below rng 120 in
  let kind_values = Array.init kind_count (fun _ -> 0.5 +. Rng.float rng) in
  let market_values = Array.init market_count (fun _ -> if Rng.below rng 3 = 0 then 1. else abroad) in
  let values = Array.init group_count (fun g -> kind_values.(g mod kind_count) *. market_values.(g / kind_count)) in
  let minimums = Array.make market_count 0 in
  for _ = 1 to 3 do
    let market = Rng.below rng market_count in
    minimums.(market) <- budget * (5 + Rng.below rng 10) / 100
  done;
  { category; budget; market_limit = budget / 4; values; minimums }

let market_penalty campaign market units =
  let excess = Float.of_int (Int.max 0 (units - campaign.market_limit)) in
  let missing = Float.of_int (Int.max 0 (campaign.minimums.(market) - units)) in
  let for_excess = concentration_weight *. excess *. excess in
  let for_missing = missing_weight *. missing in
  for_excess +. for_missing

let crowding group units =
  let excess = Float.of_int (Int.max 0 (units - group.comfortable)) in
  crowding_weight *. excess *. excess

let value_of value_per_thousand group units =
  let impressions = Float.of_int units *. group.impressions_per_unit in
  let reached = group.people *. (1. -. Maths.exp (-.impressions /. group.people)) in
  value_per_thousand *. reached /. 1000.

(** Units per campaign and group, with the totals that the limits and penalties need. *)
type plan = {
  campaigns : campaign array;
  groups : group array;
  units : int array array;
  spent : int array;
  by_group : int array;
  by_category : int array array;
  by_market : int array array;
}

let make_plan campaigns groups =
  {
    campaigns;
    groups;
    units = Array.make_matrix campaign_count group_count 0;
    spent = Array.make campaign_count 0;
    by_group = Array.make group_count 0;
    by_category = Array.make_matrix category_count group_count 0;
    by_market = Array.make_matrix campaign_count market_count 0;
  }

let budget_left plan c = plan.campaigns.(c).budget - plan.spent.(c)
let room_in_category plan c g = plan.groups.(g).category_cap - plan.by_category.(plan.campaigns.(c).category).(g)

(** Units beyond the campaign's minimum in the market; negative if some are missing. *)
let surplus plan c market = plan.by_market.(c).(market) - plan.campaigns.(c).minimums.(market)

(** What the score would gain from [delta] more units. *)
let gain plan c g delta =
  let campaign = plan.campaigns.(c) in
  let group = plan.groups.(g) in
  let value = campaign.values.(g) in
  let units = plan.units.(c).(g) in
  let in_group = plan.by_group.(g) in
  let in_market = plan.by_market.(c).(group.market) in
  let value_after = value_of value group (units + delta) in
  let value_before = value_of value group units in
  let crowding_after = crowding group (in_group + delta) in
  let crowding_before = crowding group in_group in
  let penalty_after = market_penalty campaign group.market (in_market + delta) in
  let penalty_before = market_penalty campaign group.market in_market in
  value_after -. value_before -. (crowding_after -. crowding_before) -. (penalty_after -. penalty_before)

let increase counts k delta = counts.(k) <- counts.(k) + delta

let add plan c g delta =
  increase plan.units.(c) g delta;
  increase plan.spent c delta;
  increase plan.by_group g delta;
  increase plan.by_category.(plan.campaigns.(c).category) g delta;
  increase plan.by_market.(c) plan.groups.(g).market delta

let score plan =
  let score = ref 0. in
  for c = 0 to campaign_count - 1 do
    let campaign = plan.campaigns.(c) in
    for g = 0 to group_count - 1 do
      let value = value_of campaign.values.(g) plan.groups.(g) plan.units.(c).(g) in
      score := !score +. value
    done;
    for market = 0 to market_count - 1 do
      score := !score -. market_penalty campaign market plan.by_market.(c).(market)
    done
  done;
  for g = 0 to group_count - 1 do
    let penalty = crowding plan.groups.(g) plan.by_group.(g) in
    score := !score -. penalty
  done;
  !score

(** Returns the score reached and the number of moves kept. *)
let anneal plan rng =
  let cooling = Maths.exp (Maths.ln (coldest /. hottest) /. Float.of_int moves) in
  let score = ref (score plan) in
  let kept = ref 0 in
  let temperature = ref hottest in
  for _ = 1 to moves do
    temperature := !temperature *. cooling;
    let c = Rng.below rng campaign_count in
    let a = Rng.below rng group_count in
    let b = Rng.below rng group_count in
    let units = 1 + Rng.below rng 4 in
    let kind = Rng.below rng 4 in
    let takes = kind <> 1 in
    let adds = kind <> 0 in
    let is_possible =
      ((not takes) || plan.units.(c).(a) >= units)
      && ((not adds) || room_in_category plan c b >= units)
      && if takes then not (adds && a = b) else budget_left plan c >= units
    in
    if is_possible then begin
      let change = ref 0. in
      if takes then begin
        change := !change +. gain plan c a (-units);
        add plan c a (-units)
      end;
      if adds then begin
        change := !change +. gain plan c b units;
        add plan c b units
      end;
      let relative = !change /. !temperature in
      if !change >= 0. || (relative > hopeless && Rng.float rng < Maths.exp relative) then begin
        score := !score +. !change;
        incr kept
      end
      else begin
        if takes then add plan c a units;
        if adds then add plan c b (-units)
      end
    end
  done;
  (!score, !kept)

(** The group among those allowed where [delta] more units gain most; the first of equals. *)
let best_group plan c delta is_allowed =
  let rec search g best most =
    if g = group_count then best
    else if not (is_allowed g) then search (g + 1) best most
    else
      let gain = gain plan c g delta in
      if gain > most then search (g + 1) (Some g) gain else search (g + 1) best most
  in
  search 0 None Float.neg_infinity

(** Gives the campaign one more unit in the market; false if there is no room or nothing to spare. *)
let move_into plan c market =
  let has_room g = plan.groups.(g).market = market && room_in_category plan c g > 0 in
  let is_spare g =
    let other = plan.groups.(g).market in
    other <> market && plan.units.(c).(g) > 0 && surplus plan c other > 0
  in
  match best_group plan c 1 has_room with
  | None -> false
  | Some target when budget_left plan c > 0 ->
      add plan c target 1;
      true
  | Some target -> (
      match best_group plan c (-1) is_spare with
      | None -> false
      | Some source ->
          add plan c source (-1);
          add plan c target 1;
          true)

(** Moves single units until every campaign has its minimums, or cannot; returns how many it moved. *)
let repair plan =
  let moved = ref 0 in
  for c = 0 to campaign_count - 1 do
    for market = 0 to market_count - 1 do
      while surplus plan c market < 0 && move_into plan c market do
        incr moved
      done
    done
  done;
  !moved

let count_missing plan =
  let missing = ref 0 in
  for c = 0 to campaign_count - 1 do
    for market = 0 to market_count - 1 do
      missing := !missing + Int.max 0 (-surplus plan c market)
    done
  done;
  !missing

let () =
  let groups = make_groups (Pool.make 1_000 7) in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      let plan = make_plan (Array.init campaign_count (fun _ -> draw_campaign rng)) groups in
      let annealed, kept = anneal plan rng in
      let moved = repair plan in
      Array.iter (Array.iter (Hash.add hash)) plan.units;
      Hash.add_float hash annealed;
      Hash.add_float hash (score plan);
      List.iter (Hash.add hash) [ kept; moved; count_missing plan ];
      Hash.value hash)
