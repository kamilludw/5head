let programme_count = 36
let campaign_count = 10
let screen_count = 24

(** The first screens are at stations. *)
let station_count = 8

let pivot_limit = 5_000

(** What is nearer to 0 than this counts as 0. *)
let epsilon = 1e-9

let infeasible_above = 1e-7

type relation = At_most | At_least | Equal

(** A sum of variables times coefficients, compared with a limit of at least 0. *)
type limitation = { coefficients : float array; relation : relation; limit : float }

(** Maximise the objective over variables of at least 0. *)
type programme = { objective : float array; limitations : limitation list }

type pair = { campaign : int; screen : int; attention : float; price : float }
type campaign = { id : int; goal : float; station_share : float; budget_factor : float; pairs : pair list }

let draw_between rng low range =
  let extra = range *. Rng.float rng in
  low +. extra

let draw_pair rng campaign screen =
  if Rng.below rng 100 >= 45 then None
  else
    let attention = draw_between rng 1. 9. in
    let price = draw_between rng 2. 8. in
    Some { campaign; screen; attention; price }

let draw_campaign rng id =
  let goal = draw_between rng 30. 90. in
  let station_share = draw_between rng 0.1 0.3 in
  let budget_factor = draw_between rng 0.8 0.3 in
  { id; goal; station_share; budget_factor; pairs = List.filter_map (draw_pair rng id) (List.init screen_count Fun.id) }

let draw_programme rng =
  let capacities = List.init screen_count (fun _ -> draw_between rng 20. 60.) in
  let campaigns = List.init campaign_count (draw_campaign rng) in
  let pairs = Array.of_list (List.concat_map (fun campaign -> campaign.pairs) campaigns) in
  let count_where test = Array.map (fun pair -> if test pair then 1. else 0.) pairs in
  let limit_screen screen limit =
    { coefficients = count_where (fun pair -> pair.screen = screen); relation = At_most; limit }
  in
  let limit_campaign { id; goal; station_share; budget_factor; pairs = own } =
    let is_own pair = pair.campaign = id in
    let price_sum = List.fold_left (fun sum pair -> sum +. pair.price) 0. own in
    [
      { coefficients = count_where is_own; relation = Equal; limit = goal };
      {
        coefficients = count_where (fun pair -> is_own pair && pair.screen < station_count);
        relation = At_least;
        limit = station_share *. goal;
      };
      {
        coefficients = Array.map (fun pair -> if is_own pair then pair.price else 0.) pairs;
        relation = At_most;
        limit = budget_factor *. goal *. price_sum /. Float.of_int (Int.max 1 (List.length own));
      };
    ]
  in
  {
    objective = Array.map (fun pair -> pair.attention) pairs;
    limitations = List.mapi limit_screen capacities @ List.concat_map limit_campaign campaigns;
  }

type outcome = Optimal | Infeasible | Unbounded | Gave_up

let number_of_outcome = function Optimal -> 0 | Infeasible -> 1 | Unbounded -> 2 | Gave_up -> 3

(** Column 0 holds the limits, then come the variables, the slacks and the artificials. *)
type tableau = {
  mutable pivots : int;
  mutable gains : float array;  (** what the objective gains per unit of each column; column 0 is minus its value *)
  rows : float array array;
  basis : int array;  (** the column of the basic variable of each row *)
  objective : float array;
  first_artificial : int;
  width : int;
}

let make_tableau { objective; limitations } =
  let count test = List.length (List.filter test limitations) in
  let slacks = count (fun { relation; _ } -> match relation with At_most | At_least -> true | Equal -> false) in
  let artificials = count (fun { relation; _ } -> match relation with At_least | Equal -> true | At_most -> false) in
  let first_slack = 1 + Array.length objective in
  let first_artificial = first_slack + slacks in
  let width = first_artificial + artificials in
  let slack = ref first_slack in
  let artificial = ref first_artificial in
  let take column =
    let taken = !column in
    incr column;
    taken
  in
  (* Returns the row and the column of its basic variable. *)
  let make_row { coefficients; relation; limit } =
    let row = Array.make width 0. in
    row.(0) <- limit;
    Array.blit coefficients 0 row 1 (Array.length coefficients);
    let set column value =
      row.(column) <- value;
      column
    in
    match relation with
    | At_most -> (row, set (take slack) 1.)
    | Equal -> (row, set (take artificial) 1.)
    | At_least ->
        let (_ : int) = set (take slack) (-1.) in
        (row, set (take artificial) 1.)
  in
  let rows, basis = List.split (List.map make_row limitations) in
  { pivots = 0; gains = [||]; rows = Array.of_list rows; basis = Array.of_list basis; objective; first_artificial; width }

let subtract_multiple row factor other =
  if not (Float.equal factor 0.) then
    for k = 0 to Array.length row - 1 do
      let part = factor *. other.(k) in
      row.(k) <- row.(k) -. part
    done

(** The first column after the limits and before [last] that passes the test. *)
let find_column last test =
  let rec search column = if column >= last then None else if test column then Some column else search (column + 1) in
  search 1

(** The row with the smallest ratio of its limit to its element in the column, if there is one. *)
let leaving_row { rows; basis; _ } entering =
  let leaving = ref None in
  let smallest = ref Float.infinity in
  for r = 0 to Array.length rows - 1 do
    let row = rows.(r) in
    if row.(entering) > epsilon then begin
      let ratio = row.(0) /. row.(entering) in
      let wins_tie = match !leaving with Some best -> Float.equal ratio !smallest && basis.(r) < basis.(best) | None -> false in
      if ratio < !smallest || wins_tie then begin
        leaving := Some r;
        smallest := ratio
      end
    end
  done;
  !leaving

let pivot tableau r column =
  let pivot_row = tableau.rows.(r) in
  let element = pivot_row.(column) in
  for k = 0 to Array.length pivot_row - 1 do
    pivot_row.(k) <- pivot_row.(k) /. element
  done;
  Array.iteri (fun other row -> if other <> r then subtract_multiple row row.(column) pivot_row) tableau.rows;
  subtract_multiple tableau.gains tableau.gains.(column) pivot_row;
  tableau.basis.(r) <- column;
  tableau.pivots <- tableau.pivots + 1

let maximise tableau costs =
  let columns = Array.length tableau.rows.(0) in
  tableau.gains <- Array.sub costs 0 columns;
  Array.iteri (fun r row -> subtract_multiple tableau.gains costs.(tableau.basis.(r)) row) tableau.rows;
  let rec improve () =
    match find_column columns (fun column -> tableau.gains.(column) > epsilon) with
    | None -> Optimal
    | Some entering -> (
        match leaving_row tableau entering with
        | None -> Unbounded
        | Some _ when tableau.pivots = pivot_limit -> Gave_up
        | Some leaving ->
            pivot tableau leaving entering;
            improve ())
  in
  improve ()

let drop_artificials tableau =
  let { rows; basis; first_artificial; _ } = tableau in
  for r = 0 to Array.length rows - 1 do
    if basis.(r) >= first_artificial then
      find_column first_artificial (fun column -> Float.abs rows.(r).(column) > epsilon) |> Option.iter (pivot tableau r)
  done;
  Array.map_inplace (fun row -> Array.sub row 0 first_artificial) rows

let solve tableau =
  let { objective; first_artificial; width; _ } = tableau in
  let shortfall = Array.init width (fun column -> if column < first_artificial then 0. else -1.) in
  match maximise tableau shortfall with
  | Optimal when tableau.gains.(0) > infeasible_above -> Infeasible
  | Optimal ->
      drop_artificials tableau;
      let costs = Array.make width 0. in
      Array.blit objective 0 costs 1 (Array.length objective);
      maximise tableau costs
  | outcome -> outcome

(** The value of each variable of the programme. *)
let solution { rows; basis; objective; _ } =
  let values = Array.make (Array.length objective) 0. in
  Array.iteri (fun r column -> if column <= Array.length values then values.(column - 1) <- rows.(r).(0)) basis;
  values

let add_rounded hash x =
  let scaled = x *. 1e6 in
  Hash.add hash (Float.to_int (Float.floor (scaled +. 0.5)))

let hash_result hash programme =
  let tableau = make_tableau programme in
  let outcome = solve tableau in
  Hash.add hash (number_of_outcome outcome);
  Hash.add hash tableau.pivots;
  match outcome with
  | Unbounded | Gave_up -> ()
  | Infeasible -> add_rounded hash tableau.gains.(0)
  | Optimal ->
      add_rounded hash (-.tableau.gains.(0));
      Array.iter (add_rounded hash) (solution tableau);
      (* The rows of the screens come first, so their slacks do too. *)
      let first_slack = 1 + Array.length programme.objective in
      for screen = 0 to screen_count - 1 do
        add_rounded hash (-.tableau.gains.(first_slack + screen))
      done

let () =
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to programme_count do
        hash_result hash (draw_programme rng)
      done;
      Hash.value hash)
