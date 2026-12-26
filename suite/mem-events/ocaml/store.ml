(* The log of all events, the live state and snapshots of it. *)

let snapshot_every = 40_000

type entry = { at : int;  (** in seconds *) event : State.event }
type snapshot = { events : int;  (** how many of them the state is made of *) state : State.t }
type t = { live : State.t; log : entry Dynarray.t; snapshots : snapshot Dynarray.t }

let create () =
  { live = State.empty (); log = Dynarray.create (); snapshots = Dynarray.of_list [ { events = 0; state = State.empty () } ] }

let last_at store = if Dynarray.is_empty store.log then 0 else (Dynarray.get_last store.log).at

let append store ({ at; event } as entry) =
  State.apply store.live at event;
  Dynarray.add_last store.log entry;
  let events = Dynarray.length store.log in
  if events mod snapshot_every = 0 then Dynarray.add_last store.snapshots { events; state = State.copy store.live }

(** How many items satisfy [is_before]; they must come first. *)
let partition_point items is_before =
  let rec go low high =
    if low = high then low
    else
      let middle = (low + high) / 2 in
      if is_before (Dynarray.get items middle) then go (middle + 1) high else go low middle
  in
  go 0 (Dynarray.length items)

let state_at store time =
  let until = partition_point store.log (fun entry -> entry.at <= time) in
  let later = partition_point store.snapshots (fun snapshot -> snapshot.events <= until) in
  let snapshot = Dynarray.get store.snapshots (later - 1) in
  let state = State.copy snapshot.state in
  for n = snapshot.events to until - 1 do
    let { at; event } = Dynarray.get store.log n in
    State.apply state at event
  done;
  state
