let setup_events = 400_000
let new_events = 2000
let replays = 30
let top_accounts = 5
let samples = 100

(* --- Drawing events *)

let draw_account rng (state : State.t) = 1 + Rng.below rng (State.Int_table.length state.accounts)
let draw_campaign rng (state : State.t) = 1 + Rng.below rng (State.Int_table.length state.campaigns)

let open_account rng (state : State.t) : State.event =
  let account = State.Int_table.length state.accounts + 1 in
  Account_opened { account; name = Printf.sprintf "account %d" account; credit_cents = Rng.below rng 50_000 }

let create_campaign rng (state : State.t) : State.event =
  let campaign = State.Int_table.length state.campaigns + 1 in
  let account = draw_account rng state in
  let budget_cents = 2000 + Rng.below rng 10_000 in
  Campaign_created { campaign; account; name = Printf.sprintf "campaign %d" campaign; budget_cents }

let draw_event rng state : State.event =
  let k = Rng.below rng 1000 in
  if k < 5 then open_account rng state
  else if k < 30 then create_campaign rng state
  else if k < 70 then
    let account = draw_account rng state in
    Deposited { account; cents = 1000 + Rng.below rng 6000 }
  else
    let campaign = draw_campaign rng state in
    if k < 80 then Paused { campaign }
    else if k < 100 then Resumed { campaign }
    else if k < 120 then
      let siblings = (State.account state (State.campaign state campaign).account).campaigns in
      let into = Dynarray.get siblings (Rng.below rng (Dynarray.length siblings)) in
      Budget_moved { from = campaign; into; cents = 1 + Rng.below rng 3000 }
    else if k < 140 then Refunded { campaign; cents = 1 + Rng.below rng 500 }
    else
      let screen = 1 + Rng.below rng 100_000 in
      let cents = 1 + Rng.below rng 300 in
      Played { campaign; screen; cents; impressions = 1 + Rng.below rng 200 }

let append_next (store : Store.t) rng draw =
  let at = Store.last_at store + 1 + Rng.below rng 20 in
  Store.append store { at; event = draw rng store.live }

(* --- The hash *)

let sum table number = State.Int_table.fold (fun _ item total -> total + number item) table 0

let most_spent (a : State.account) (b : State.account) =
  match Int.compare b.spent_cents a.spent_cents with 0 -> Int.compare a.id b.id | order -> order

let hash_account hash (account : State.account) =
  Hash.add hash account.id;
  Hash.add_string hash account.name;
  Hash.add hash account.spent_cents;
  Hash.add hash (Dynarray.length account.campaigns)

let hash_campaign hash (campaign : State.campaign) =
  Hash.add hash campaign.id;
  Hash.add hash campaign.account;
  Hash.add_string hash campaign.name;
  Hash.add hash campaign.budget_cents;
  Hash.add hash campaign.spent_cents;
  Hash.add hash campaign.impressions;
  Hash.add hash campaign.plays;
  Hash.add hash campaign.refused;
  Hash.add hash campaign.last_play_at;
  Hash.add hash campaign.last_screen;
  Hash.add hash (Option.value campaign.paused_at ~default:0);
  Hash.add hash campaign.paused_seconds

let hash_state hash rng ({ accounts; campaigns; ignored } as state : State.t) =
  let campaign_count = State.Int_table.length campaigns in
  Hash.add hash (State.Int_table.length accounts);
  Hash.add hash campaign_count;
  Hash.add hash ignored;
  Hash.add hash (sum accounts (fun account -> account.balance_cents));
  Hash.add hash (sum accounts (fun account -> account.spent_cents));
  Hash.add hash (sum campaigns (fun campaign -> campaign.budget_cents));
  Hash.add hash (sum campaigns (fun campaign -> campaign.impressions));
  Hash.add hash (sum campaigns (fun campaign -> campaign.plays));
  Hash.add hash (sum campaigns (fun campaign -> campaign.refused));
  Hash.add hash (sum campaigns (fun campaign -> campaign.paused_seconds));

  State.Int_table.to_seq_values accounts |> List.of_seq |> List.sort most_spent |> List.take top_accounts
  |> List.iter (hash_account hash);
  if campaign_count > 0 then
    for _ = 1 to samples do
      hash_campaign hash (State.campaign state (draw_campaign rng state))
    done

let () =
  let store = Store.create () in
  let setup = Rng.create 1 in
  append_next store setup open_account;
  append_next store setup create_campaign;
  for _ = 3 to setup_events do
    append_next store setup draw_event
  done;

  Bench.run (fun i ->
      let rng = Rng.create (i + 10) in
      let hash = Hash.create () in
      for _ = 1 to new_events do
        append_next store rng draw_event
      done;
      for _ = 1 to replays do
        let time = Rng.below rng (Store.last_at store + 1) in
        hash_state hash rng (Store.state_at store time)
      done;
      Hash.value hash)
