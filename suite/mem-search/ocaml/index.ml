(* An inverted index that ranks by BM25. *)

module String_table = Hashtbl.Make (String)
module Int_table = Hashtbl.Make (Int)

let k1 = 1.2
let b = 0.75

type posting = { doc : int; count : int }
type result = { doc : int; score : float }

(** The best result is the least. *)
let compare_results a b = match Float.compare b.score a.score with 0 -> Int.compare a.doc b.doc | order -> order

(** The worst result is on top. *)
module Worst_first = Pqueue.MakeMax (struct
  type t = result

  let compare = compare_results
end)

type t = {
  mutable total_length : int;
  postings : posting Dynarray.t String_table.t;  (** sorted by document *)
  lengths : int Int_table.t;
}

let create () = { total_length = 0; postings = String_table.create 32_768; lengths = Int_table.create 32_768 }
let is_token_char c = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')

(** Calls [f] with every word of the text, in lower case. *)
let iter_tokens f text =
  let lower = String.lowercase_ascii text in
  let size = String.length lower in
  let rec token_end at = if at < size && is_token_char lower.[at] then token_end (at + 1) else at in
  let rec go at =
    if at < size then begin
      let stop = token_end at in
      if stop > at then f (String.sub lower at (stop - at));
      go (stop + 1)
    end
  in
  go 0

(** How often each term occurs. *)
let count_terms text =
  let counts = String_table.create 128 in
  iter_tokens
    (fun term ->
      match String_table.find_opt counts term with Some count -> incr count | None -> String_table.add counts term (ref 1))
    text;
  counts

(** [doc] must be higher than any before it. *)
let add index doc text =
  let length = ref 0 in
  String_table.iter
    (fun term { contents = count } ->
      length := !length + count;
      let postings =
        match String_table.find_opt index.postings term with
        | Some postings -> postings
        | None ->
            let postings = Dynarray.create () in
            String_table.add index.postings term postings;
            postings
      in
      Dynarray.add_last postings { doc; count })
    (count_terms text);
  Int_table.add index.lengths doc !length;
  index.total_length <- index.total_length + !length

(** The place of the first posting of [doc] or a later document. *)
let find_posting postings doc =
  let rec go low high =
    if low = high then low
    else
      let middle = (low + high) / 2 in
      if (Dynarray.get postings middle : posting).doc < doc then go (middle + 1) high else go low middle
  in
  go 0 (Dynarray.length postings)

let remove_at items at =
  Dynarray.blit ~src:items ~src_pos:(at + 1) ~dst:items ~dst_pos:at ~len:(Dynarray.length items - at - 1);
  Dynarray.remove_last items

(** [text] must be what the document was added with. *)
let remove index doc text =
  String_table.iter
    (fun term _ ->
      let postings = String_table.find index.postings term in
      remove_at postings (find_posting postings doc);
      if Dynarray.is_empty postings then String_table.remove index.postings term)
    (count_terms text);
  index.total_length <- index.total_length - Int_table.find index.lengths doc;
  Int_table.remove index.lengths doc

let term_count index = String_table.length index.postings

let distinct_terms text =
  let terms = ref [] in
  iter_tokens (fun term -> if not (List.exists (String.equal term) !terms) then terms := term :: !terms) text;
  List.rev !terms

(** A record of its own, so that adding to it allocates nothing. *)
type total = { mutable sum : float }

(** Adds to the score of every document in the postings of one term. *)
let add_scores index scores postings =
  let docs = Float.of_int (Int_table.length index.lengths) in
  let average = Float.of_int index.total_length /. docs in
  let df = Float.of_int (Dynarray.length postings) in
  let idf = Maths.ln (1. +. ((docs -. df +. 0.5) /. (df +. 0.5))) in
  Dynarray.iter
    (fun ({ doc; count } : posting) ->
      let count = Float.of_int count in
      let relative_length = b *. Float.of_int (Int_table.find index.lengths doc) /. average in
      let norm = k1 *. (1. -. b +. relative_length) in
      let score = idf *. (count *. (k1 +. 1.)) /. (count +. norm) in
      match Int_table.find_opt scores doc with
      | Some total -> total.sum <- total.sum +. score
      | None -> Int_table.add scores doc { sum = score })
    postings

(** The best [limit] documents for the words of the query, best first. *)
let search index query limit =
  let scores = Int_table.create 1024 in
  let add_term term = Option.iter (add_scores index scores) (String_table.find_opt index.postings term) in
  List.iter add_term (distinct_terms query);
  let top = Worst_first.create () in
  Int_table.iter
    (fun doc { sum } ->
      let result = { doc; score = sum } in
      if Worst_first.length top < limit then Worst_first.add top result
      else if compare_results result (Worst_first.get_max_elt top) < 0 then begin
        Worst_first.remove_max top;
        Worst_first.add top result
      end)
    scores;
  List.sort compare_results (Worst_first.fold_unordered (fun results result -> result :: results) [] top)
