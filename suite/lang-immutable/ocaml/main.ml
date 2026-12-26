let campaign_count = 200
let steps = 40_000
let steps_per_hash = 2000
let undo_limit = 50

(* States share these records and arrays, so an array is never changed once it is part of a state. *)
type creative = { id : int; weight : int; approved : bool }
type line_item = { id : int; bid_cents : int; impressions : int; creatives : creative array }
type campaign = { id : int; name : string; budget_cents : int; paused : bool; line_items : line_item array }
type state = { revision : int; campaigns : campaign array }
type line_item_path = { campaign : int; line_item : int }
type creative_path = { in_line_item : line_item_path; creative : int }

type action =
  | Rename_campaign of { campaign : int; name : string }
  | Set_budget of { campaign : int; budget_cents : int }
  | Set_paused of { campaign : int; paused : bool }
  | Add_line_item of { campaign : int; line_item : line_item }
  | Remove_line_item of line_item_path
  | Set_bid of line_item_path * int
  | Deliver of line_item_path * int
  | Add_creative of line_item_path * creative
  | Remove_creative of creative_path
  | Set_weight of creative_path * int
  | Approve of creative_path

(* From here to [reduce], [None] stands for no effect. *)
let ( let* ) = Option.bind
let ( let+ ) option f = Option.map f option

(** Copies the list with a new version of the entry that [is_wanted]. *)
let update_entry is_wanted items update =
  let* at = Array.find_index is_wanted items in
  let+ next = update items.(at) in
  let copy = Array.copy items in
  copy.(at) <- next;
  copy

let add_entry items item = Array.append items [| item |]

let remove_entry is_wanted items =
  let length = Array.length items in
  if length = 1 then None
  else
    let+ at = Array.find_index is_wanted items in
    Array.append (Array.sub items 0 at) (Array.sub items (at + 1) (length - at - 1))

let update_campaign state id update =
  let+ campaigns = update_entry (fun (campaign : campaign) -> campaign.id = id) state.campaigns update in
  { revision = state.revision + 1; campaigns }

let update_line_item state { campaign; line_item } update =
  update_campaign state campaign (fun campaign ->
      let+ line_items = update_entry (fun (item : line_item) -> item.id = line_item) campaign.line_items update in
      { campaign with line_items })

let update_creative state { in_line_item; creative } update =
  update_line_item state in_line_item (fun line_item ->
      let+ creatives = update_entry (fun (entry : creative) -> entry.id = creative) line_item.creatives update in
      { line_item with creatives })

let reduce state = function
  | Rename_campaign { campaign; name } -> update_campaign state campaign (fun campaign -> Some { campaign with name })
  | Set_budget { campaign; budget_cents } ->
      update_campaign state campaign (fun campaign -> Some { campaign with budget_cents })
  | Set_paused { campaign; paused } ->
      update_campaign state campaign (fun campaign ->
          if Bool.equal campaign.paused paused then None else Some { campaign with paused })
  | Add_line_item { campaign; line_item } ->
      update_campaign state campaign (fun campaign ->
          Some { campaign with line_items = add_entry campaign.line_items line_item })
  | Remove_line_item { campaign; line_item } ->
      update_campaign state campaign (fun campaign ->
          let+ line_items = remove_entry (fun (item : line_item) -> item.id = line_item) campaign.line_items in
          { campaign with line_items })
  | Set_bid (at, bid_cents) -> update_line_item state at (fun line_item -> Some { line_item with bid_cents })
  | Deliver (at, more) ->
      update_line_item state at (fun line_item -> Some { line_item with impressions = line_item.impressions + more })
  | Add_creative (at, creative) ->
      update_line_item state at (fun line_item ->
          Some { line_item with creatives = add_entry line_item.creatives creative })
  | Remove_creative { in_line_item; creative } ->
      update_line_item state in_line_item (fun line_item ->
          let+ creatives = remove_entry (fun (entry : creative) -> entry.id = creative) line_item.creatives in
          { line_item with creatives })
  | Set_weight (at, weight) -> update_creative state at (fun creative -> Some { creative with weight })
  | Approve at ->
      update_creative state at (fun creative -> if creative.approved then None else Some { creative with approved = true })

module History = struct
  type t = {
    past : state list;  (** the latest first; at most [undo_limit] *)
    present : state;
    future : state list;  (** the next to redo first *)
  }

  let dispatch history action =
    match reduce history.present action with
    | None -> history
    | Some next -> { past = List.take undo_limit (history.present :: history.past); present = next; future = [] }

  let undo history =
    match history.past with
    | [] -> history
    | previous :: past -> { past; present = previous; future = history.present :: history.future }

  let redo history =
    match history.future with
    | [] -> history
    | next :: future -> { past = history.present :: history.past; present = next; future }
end

let rec repeat count change value = if count = 0 then value else repeat (count - 1) change (change value)

(** Random numbers, and the last id given out. *)
type source = { rng : Rng.t; mutable last_id : int }

let next_id source =
  source.last_id <- source.last_id + 1;
  source.last_id

let draw_budget source = 1000 * (1 + Rng.below source.rng 500)
let draw_bid source = 100 + Rng.below source.rng 900
let draw_weight source = 1 + Rng.below source.rng 10
let campaign_name number = "Campaign " ^ string_of_int number

let draw_creative source =
  let id = next_id source in
  let weight = draw_weight source in
  { id; weight; approved = false }

let draw_first_state source =
  let draw_drafted_creative _ =
    let creative = draw_creative source in
    { creative with approved = Rng.below source.rng 2 = 1 }
  in
  let draw_line_item _ =
    let id = next_id source in
    let bid_cents = draw_bid source in
    let count = 1 + Rng.below source.rng 6 in
    { id; bid_cents; impressions = 0; creatives = Array.init count draw_drafted_creative }
  in
  let draw_campaign _ =
    let id = next_id source in
    let budget_cents = draw_budget source in
    let count = 4 + Rng.below source.rng 9 in
    { id; name = campaign_name id; budget_cents; paused = false; line_items = Array.init count draw_line_item }
  in
  { revision = 0; campaigns = Array.init campaign_count draw_campaign }

let pick source items = items.(Rng.below source.rng (Array.length items))

let draw_action source state =
  let { id = campaign; line_items; _ } : campaign = pick source state.campaigns in
  let { id = line_item; creatives; _ } : line_item = pick source line_items in
  let { id = creative; _ } : creative = pick source creatives in
  let in_line_item = { campaign; line_item } in
  let at = { in_line_item; creative } in
  match Rng.below source.rng 11 with
  | 0 -> Rename_campaign { campaign; name = campaign_name (Rng.below source.rng 1000) }
  | 1 -> Set_budget { campaign; budget_cents = draw_budget source }
  | 2 -> Set_paused { campaign; paused = Rng.below source.rng 2 = 1 }
  | 3 ->
      let id = next_id source in
      let bid_cents = draw_bid source in
      Add_line_item { campaign; line_item = { id; bid_cents; impressions = 0; creatives = [| draw_creative source |] } }
  | 4 -> Remove_line_item in_line_item
  | 5 -> Set_bid (in_line_item, draw_bid source)
  | 6 -> Deliver (in_line_item, 1 + Rng.below source.rng 1000)
  | 7 -> Add_creative (in_line_item, draw_creative source)
  | 8 -> Remove_creative at
  | 9 -> Set_weight (at, draw_weight source)
  | _ -> Approve at

let sum_by value items = Array.fold_left (fun sum item -> sum + value item) 0 items

let hash_line_item hash (line_item : line_item) =
  Hash.add hash line_item.id;
  Hash.add hash line_item.bid_cents;
  Hash.add hash line_item.impressions;
  Hash.add hash (Array.length line_item.creatives);
  Hash.add hash (sum_by (fun creative -> if creative.approved then creative.weight else 0) line_item.creatives)

let hash_state hash state =
  Hash.add hash state.revision;
  Array.iter
    (fun campaign ->
      Hash.add hash campaign.id;
      Hash.add_string hash campaign.name;
      Hash.add hash campaign.budget_cents;
      Hash.add hash (Bool.to_int campaign.paused);
      Hash.add hash (Array.length campaign.line_items);
      Array.iter (hash_line_item hash) campaign.line_items)
    state.campaigns

let hash_totals hash state =
  let impressions campaign = sum_by (fun line_item -> line_item.impressions) campaign.line_items in
  Hash.add hash state.revision;
  Hash.add hash (sum_by (fun campaign -> campaign.budget_cents) state.campaigns);
  Hash.add hash (sum_by impressions state.campaigns)

let take_step source (history : History.t) =
  if Rng.below source.rng 50 = 0 then
    let undos = 1 + Rng.below source.rng 60 in
    let redos = Rng.below source.rng (undos + 1) in
    history |> repeat undos History.undo |> repeat redos History.redo
  else History.dispatch history (draw_action source history.present)

let () =
  let setup = { rng = Rng.create 5; last_id = 0 } in
  let first = draw_first_state setup in
  Bench.run (fun i ->
      let source = { rng = Rng.create i; last_id = setup.last_id } in
      let hash = Hash.create () in
      let history = ref { History.past = []; present = first; future = [] } in
      for step = 1 to steps do
        history := take_step source !history;
        if step mod steps_per_hash = 0 then hash_state hash !history.present
      done;
      List.iter (hash_totals hash) (List.rev !history.past);
      Hash.value hash)
