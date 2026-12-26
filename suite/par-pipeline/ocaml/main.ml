module Chan = Domainslib.Chan
module Table = Stages.Table

let round_blocks = 240
let enrichers = 2
let queue_size = 4

(** Starts a domain per thread of the pipeline. A sender ends with [None]. *)
let run_pipeline log tables first_block =
  let parsed = Array.init enrichers (fun _ -> Chan.make_bounded queue_size) in
  let enriched = Chan.make_bounded queue_size in
  let parse () =
    for n = 0 to round_blocks - 1 do
      let block = first_block + n in
      Chan.send parsed.(n mod enrichers) (Some (Stages.parse_block log.(block) block))
    done;
    Array.iter (fun queue -> Chan.send queue None) parsed
  in
  let rec enrich queue =
    match Chan.recv queue with
    | Some batch ->
        Chan.send enriched (Some (Stages.enrich tables batch));
        enrich queue
    | None -> Chan.send enriched None
  in
  let rec aggregate totals senders =
    if senders = 0 then totals
    else
      match Chan.recv enriched with
      | Some batch ->
          Stages.add_batch totals batch;
          aggregate totals senders
      | None -> aggregate totals (senders - 1)
  in
  let parser = Domain.spawn parse in
  let enriching = Array.map (fun queue -> Domain.spawn (fun () -> enrich queue)) parsed in
  let aggregator = Domain.spawn (fun () -> aggregate (Stages.make_totals ()) enrichers) in
  Domain.join parser;
  Array.iter Domain.join enriching;
  Domain.join aggregator

let sorted table = List.sort (fun (a, _) (b, _) -> String.compare a b) (List.of_seq (Table.to_seq table))

let hash_place hash (key, (place : Stages.place_totals)) =
  Hash.add_string hash key;
  List.iter (Hash.add hash) [ place.plays; place.qualified; place.impressions; place.revenue_cents ]

let hash_campaign hash (name, (campaign : Stages.campaign_totals)) =
  Hash.add_string hash name;
  Hash.add_string hash campaign.advertiser;
  List.iter (Hash.add hash)
    [ campaign.plays; campaign.revenue_cents; Table.length campaign.screens; campaign.last.id ];
  Hash.add_string hash campaign.last.screen

let () =
  let screens = Pool.make 5000 1 in
  let log = Play_log.make screens in
  let tables = Stages.make_tables screens in
  Bench.run (fun i ->
      let first_block = Rng.below (Rng.create i) (Play_log.block_count - round_blocks + 1) in
      let { Stages.rejects; places; campaigns } = run_pipeline log tables first_block in
      let hash = Hash.create () in
      List.iter (Hash.add hash) [ rejects.unreadable; rejects.forged; rejects.unknown ];
      List.iter (hash_place hash) (sorted places);
      List.iter (hash_campaign hash) (sorted campaigns);
      Hash.value hash)
