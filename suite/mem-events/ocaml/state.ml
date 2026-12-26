(* The state of accounts and campaigns, and what each event does to it. *)

module Int_table = Hashtbl.Make (Int)

type event =
  | Account_opened of { account : int; name : string; credit_cents : int }
  | Campaign_created of { campaign : int; account : int; name : string; budget_cents : int }
  | Deposited of { account : int; cents : int }
  | Paused of { campaign : int }
  | Resumed of { campaign : int }
  | Budget_moved of { from : int; into : int; cents : int }
  | Refunded of { campaign : int; cents : int }
  | Played of { campaign : int; screen : int; cents : int; impressions : int }

type account = {
  id : int;
  name : string;
  credit_cents : int;
  mutable balance_cents : int;
  mutable spent_cents : int;
  campaigns : int Dynarray.t;
}

type campaign = {
  id : int;
  account : int;
  name : string;
  mutable budget_cents : int;
  mutable spent_cents : int;
  mutable impressions : int;
  mutable plays : int;
  mutable refused : int;
  mutable last_play_at : int;
  mutable last_screen : int;
  mutable paused_at : int option;
  mutable paused_seconds : int;
}

type t = { accounts : account Int_table.t; campaigns : campaign Int_table.t; mutable ignored : int }

let empty () = { accounts = Int_table.create 64; campaigns = Int_table.create 64; ignored = 0 }

(** Shares nothing that changes with the original. *)
let copy state =
  let accounts = Int_table.copy state.accounts in
  let campaigns = Int_table.copy state.campaigns in
  Int_table.filter_map_inplace
    (fun _ (account : account) -> Some { account with campaigns = Dynarray.copy account.campaigns })
    accounts;
  Int_table.filter_map_inplace (fun _ (campaign : campaign) -> Some { campaign with id = campaign.id }) campaigns;
  { accounts; campaigns; ignored = state.ignored }

(* Events only name accounts and campaigns that exist. *)

let account state id = Int_table.find state.accounts id
let campaign state id = Int_table.find state.campaigns id
let ignore_event state = state.ignored <- state.ignored + 1

let play state at (campaign : campaign) ~screen ~cents ~impressions =
  let account = account state campaign.account in
  let is_over_budget = campaign.spent_cents + cents > campaign.budget_cents in
  let is_over_credit = account.balance_cents - cents < -account.credit_cents in
  if Option.is_some campaign.paused_at || is_over_budget || is_over_credit then campaign.refused <- campaign.refused + 1
  else begin
    campaign.spent_cents <- campaign.spent_cents + cents;
    campaign.impressions <- campaign.impressions + impressions;
    campaign.plays <- campaign.plays + 1;
    campaign.last_play_at <- at;
    campaign.last_screen <- screen;
    account.spent_cents <- account.spent_cents + cents;
    account.balance_cents <- account.balance_cents - cents
  end

let apply state at = function
  | Account_opened { account = id; name; credit_cents } ->
      Int_table.replace state.accounts id
        { id; name; credit_cents; balance_cents = 0; spent_cents = 0; campaigns = Dynarray.create () }
  | Campaign_created { campaign = id; account = owner; name; budget_cents } ->
      Int_table.replace state.campaigns id
        {
          id;
          account = owner;
          name;
          budget_cents;
          spent_cents = 0;
          impressions = 0;
          plays = 0;
          refused = 0;
          last_play_at = 0;
          last_screen = 0;
          paused_at = None;
          paused_seconds = 0;
        };
      Dynarray.add_last (account state owner).campaigns id
  | Deposited { account = id; cents } ->
      let account = account state id in
      account.balance_cents <- account.balance_cents + cents
  | Paused { campaign = id } ->
      let campaign = campaign state id in
      if Option.is_some campaign.paused_at then ignore_event state else campaign.paused_at <- Some at
  | Resumed { campaign = id } -> (
      let campaign = campaign state id in
      match campaign.paused_at with
      | None -> ignore_event state
      | Some since ->
          campaign.paused_at <- None;
          campaign.paused_seconds <- campaign.paused_seconds + at - since)
  | Budget_moved { from; into; cents } ->
      let from = campaign state from in
      let into = campaign state into in
      let cents = Int.min cents (from.budget_cents - from.spent_cents) in
      from.budget_cents <- from.budget_cents - cents;
      into.budget_cents <- into.budget_cents + cents
  | Refunded { campaign = id; cents } ->
      let campaign = campaign state id in
      let account = account state campaign.account in
      let cents = Int.min cents campaign.spent_cents in
      campaign.spent_cents <- campaign.spent_cents - cents;
      account.spent_cents <- account.spent_cents - cents;
      account.balance_cents <- account.balance_cents + cents
  | Played { campaign = id; screen; cents; impressions } -> play state at (campaign state id) ~screen ~cents ~impressions
