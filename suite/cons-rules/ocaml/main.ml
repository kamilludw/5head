let rule_count = 120

let number_of_kind : Parser.error_kind -> int = function
  | Unexpected_character -> 0
  | Unterminated_string -> 1
  | Number_too_large -> 2
  | Unexpected_token -> 3
  | Unknown_field -> 4
  | Unknown_category -> 5
  | Type_mismatch -> 6

let comparisons = [| "<"; "<="; ">"; ">="; "=="; "!=" |]
let pick rng options = options.(Rng.below rng (Array.length options))

let draw_list rng options =
  String.concat ", " (List.init (1 + Rng.below rng 5) (fun _ -> Printf.sprintf "\"%s\"" (pick rng options)))

(* Arguments are evaluated in no fixed order, so of several draws each gets a [let] of its own. *)
let draw_test rng =
  let op = pick rng comparisons in
  match Rng.below rng 12 with
  | 0 -> Printf.sprintf "country in (%s)" (draw_list rng Pool.countries)
  | 1 -> Printf.sprintf "country not in (%s)" (draw_list rng Pool.countries)
  | 2 -> Printf.sprintf "venue in (%s)" (draw_list rng Pool.venues)
  | 3 ->
      let op = if Rng.below rng 2 = 0 then "==" else "!=" in
      Printf.sprintf "venue %s \"%s\"" op (pick rng Pool.venues)
  | 4 -> Printf.sprintf "tag has \"%s\"" (pick rng Pool.tags)
  | 5 -> Printf.sprintf "floor %s %d" op (50 + Rng.below rng 1950)
  | 6 -> Printf.sprintf "%d %s impressions" (Rng.below rng 200_000) op
  | 7 ->
      let low = Rng.below rng 9 in
      Printf.sprintf "between(open, %d, %d)" low (low - 1 + Rng.below rng 6)
  | 8 -> Printf.sprintf "blocks(%d)" (Rng.below rng 24)
  | 9 -> Printf.sprintf "width * height %s %d * 1000000" op (1 + Rng.below rng 8)
  | 10 ->
      let hours = 10 + Rng.below rng 8 in
      Printf.sprintf "close - open %s %d + %d" op hours (Rng.below rng 5)
  | _ when Rng.below rng 2 = 0 -> "true"
  | _ ->
      let a = Rng.below rng 9 in
      let b = Rng.below rng 9 in
      let c = Rng.below rng 9 in
      Printf.sprintf "%d * 2 %s %d - %d" a op b c

(** Parts go without brackets half of the time, which leaves their grouping to precedence. *)
let rec draw_rule rng depth =
  if depth = 0 || Rng.below rng 5 = 0 then draw_test rng
  else
    let draw_part _ =
      let part = draw_rule rng (depth - 1) in
      if Rng.below rng 2 = 0 then "(" ^ part ^ ")" else part
    in
    match Rng.below rng 5 with
    | 0 -> "not " ^ draw_part ()
    | kind -> String.concat (if kind <= 2 then " and " else " or ") (List.init (2 + Rng.below rng 3) draw_part)

let stray_characters = "\"(),<$&x9"

let invalid_tests =
  [| "floor == \"GB\""; "country < 5"; "venue == 5"; "country * 2 > 5"; "blocks(24)"; "floor < 1000000001" |]

let damage rng text =
  let kind = Rng.below rng 3 in
  let before, after = String.cut_first (Rng.below rng (String.length text)) text in
  match kind with
  | 0 -> before
  | 1 -> Printf.sprintf "%s%c%s" before stray_characters.[Rng.below rng (String.length stray_characters)] after
  | _ -> Printf.sprintf "%s and %s" text (pick rng invalid_tests)

let hash_matches hash pool rule =
  let count = ref 0 in
  let id_sum = ref 0 in
  Array.iter
    (fun (screen : Pool.screen) ->
      if Rule.matches screen rule then begin
        incr count;
        id_sum := !id_sum + screen.id
      end)
    pool;
  Hash.add hash !count;
  Hash.add hash !id_sum

let () =
  let pool = Pool.make 6_000 6 in
  Bench.run (fun i ->
      let hash = Hash.create () in
      let rng = Rng.create i in
      for _ = 1 to rule_count do
        let text = draw_rule rng 3 in
        let text = if Rng.below rng 8 = 0 then damage rng text else text in
        match Parser.parse text with
        | rule ->
            let rule = Rule.simplify rule in
            Hash.add_string hash (Rule.to_string rule);
            hash_matches hash pool rule
        | exception Parser.Error { kind; at } ->
            Hash.add hash (number_of_kind kind);
            Hash.add hash at
      done;
      Hash.value hash)
