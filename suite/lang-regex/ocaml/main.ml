module Table = Hashtbl.Make (String)

let log_lines = 40_000
let lines = 13_000
let date = Re.Perl.compile_pat "([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})Z"
let url = Re.Perl.compile_pat {|(https?)://([a-z0-9.-]+)(/[a-z0-9/_-]*)\?([a-z0-9=&_-]+)|}
let email = Re.Perl.compile_pat {|([a-z0-9._+-]+)@([a-z0-9-]+(?:\.[a-z0-9-]+)+)|}
let price = Re.Perl.compile_pat {|(EUR|GBP|SEK) ([0-9]+)\.([0-9]{2})|}
let ip = Re.Perl.compile_pat {|\b([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\.([0-9]{1,3})\b|}
let tag = Re.Perl.compile_pat "#([a-z][a-z0-9_]*)"

type host_use = { mutable matches : int; mutable parameters : int; mutable path_bytes : int }
type spend = { mutable payments : int; mutable cents : int }

let iter_matches pattern text f = Seq.iter f (Re.Seq.all pattern text)
let int_group groups n = int_of_string (Re.Group.get groups n)

let find_or_add table key make =
  match Table.find_opt table key with
  | Some value -> value
  | None ->
      let value = make () in
      Table.add table key value;
      value

let count table key = incr (find_or_add table key (fun () -> ref 0))

(** Goes over the entries in the order of their keys, and hashes these. *)
let hash_sorted hash table hash_value =
  Table.to_seq table |> List.of_seq
  |> List.sort (fun (a, _) (b, _) -> String.compare a b)
  |> List.iter (fun (key, value) ->
         Hash.add_string hash key;
         hash_value value)

let hash_counts hash counts = hash_sorted hash counts (fun count -> Hash.add hash !count)

let scan_dates hash text =
  let months = Array.make 12 0 in
  let seconds = ref 0 in
  iter_matches date text (fun groups ->
      let month = int_group groups 2 - 1 in
      months.(month) <- months.(month) + 1;
      seconds := !seconds + (int_group groups 4 * 3600) + (int_group groups 5 * 60) + int_group groups 6);
  Array.iter (Hash.add hash) months;
  Hash.add hash !seconds

let scan_urls hash text =
  let hosts = Table.create 128 in
  let secure = ref 0 in
  iter_matches url text (fun groups ->
      if String.equal (Re.Group.get groups 1) "https" then incr secure;
      let use = find_or_add hosts (Re.Group.get groups 2) (fun () -> { matches = 0; parameters = 0; path_bytes = 0 }) in
      use.matches <- use.matches + 1;
      use.parameters <- use.parameters + List.length (String.split_on_char '&' (Re.Group.get groups 4));
      use.path_bytes <- use.path_bytes + String.length (Re.Group.get groups 3));
  hash_sorted hash hosts (fun use -> List.iter (Hash.add hash) [ use.matches; use.parameters; use.path_bytes ]);
  Hash.add hash !secure

let scan_emails hash text =
  let domains = Table.create 16 in
  let name_bytes = ref 0 in
  iter_matches email text (fun groups ->
      count domains (Re.Group.get groups 2);
      name_bytes := !name_bytes + String.length (Re.Group.get groups 1));
  hash_counts hash domains;
  Hash.add hash !name_bytes

let scan_prices hash text =
  let currencies = Table.create 16 in
  iter_matches price text (fun groups ->
      let spend = find_or_add currencies (Re.Group.get groups 1) (fun () -> { payments = 0; cents = 0 }) in
      spend.payments <- spend.payments + 1;
      spend.cents <- spend.cents + (int_group groups 2 * 100) + int_group groups 3);
  hash_sorted hash currencies (fun spend -> List.iter (Hash.add hash) [ spend.payments; spend.cents ])

let scan_ips hash text =
  let bad = ref 0 in
  iter_matches ip text (fun groups ->
      let numbers = List.map (int_group groups) [ 1; 2; 3; 4 ] in
      if List.exists (fun n -> n > 255) numbers then incr bad
      else Hash.add hash (List.fold_left (fun address n -> (address lsl 8) + n) 0 numbers));
  Hash.add hash !bad

let scan_tags hash text =
  let tags = Table.create 512 in
  iter_matches tag text (fun groups -> count tags (Re.Group.get groups 1));
  hash_counts hash tags

let () =
  let rng = Rng.create 1 in
  let log = Buffer.create 4_000_000 in
  let add_line _ =
    let start = Buffer.length log in
    Buffer.add_string log (Log.make_line rng);
    start
  in
  let starts = Array.init log_lines add_line in
  let log = Buffer.contents log in
  let start_of line = if line = log_lines then String.length log else starts.(line) in
  Bench.run (fun i ->
      let first = Rng.below (Rng.create i) (log_lines - lines + 1) in
      let start = start_of first in
      let text = String.sub log start (start_of (first + lines) - start) in
      let hash = Hash.create () in
      List.iter (fun scan -> scan hash text) [ scan_dates; scan_urls; scan_emails; scan_prices; scan_ips; scan_tags ];
      let masked = Re.replace email ~f:(fun groups -> "***@" ^ Re.Group.get groups 2) text in
      if i mod 8 = 7 then Hash.add_bytes hash (Bytes.of_string masked) else Hash.add hash (String.length masked);
      Hash.value hash)
