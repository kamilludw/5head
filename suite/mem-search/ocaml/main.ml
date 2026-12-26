let word_count = 20_000
let text_count = 30_000
let live_count = 20_000

let syllables =
  String.split_on_char ' ' "ba cor den el fi gra hu in jo kel li mon ne or pa qui ra sto ti ul ver wa xe zo" |> Array.of_list

let separators = Array.append (Array.make 13 " ") [| ", "; ". "; "-" |]

let make_words rng =
  Array.init word_count (fun _ ->
      let count = 2 + Rng.below rng 3 in
      String.concat "" (List.init count (fun _ -> syllables.(Rng.below rng 24))))

let make_text rng words count =
  let text = Buffer.create (count * 10) in
  for n = 1 to count do
    let u = Rng.float rng in
    let word = words.(Float.to_int (u *. u *. u *. Float.of_int word_count)) in
    Buffer.add_string text (if Rng.below rng 8 = 0 then String.capitalize_ascii word else word);
    if n < count then Buffer.add_string text separators.(Rng.below rng 16)
  done;
  Buffer.contents text

let () =
  let words = make_words (Rng.create 1) in
  let text_rng = Rng.create 2 in
  let texts =
    Array.init text_count (fun _ ->
        let count = 20 + Rng.below text_rng 80 in
        make_text text_rng words count)
  in
  let text_of doc = texts.(doc mod text_count) in
  let index = Index.create () in
  let live = Array.init live_count Fun.id in
  Array.iter (fun doc -> Index.add index doc (text_of doc)) live;
  let next_doc = ref live_count in

  Bench.run (fun i ->
      let rng = Rng.create (i + 10) in
      let hash = Hash.create () in
      for _ = 1 to 100 do
        let slot = Rng.below rng live_count in
        Index.remove index live.(slot) (text_of live.(slot));
        Index.add index !next_doc (text_of !next_doc);
        live.(slot) <- !next_doc;
        incr next_doc
      done;
      for _ = 1 to 60 do
        let results = Index.search index (make_text rng words 3) 10 in
        Hash.add hash (List.length results);
        List.iter
          (fun ({ doc; score } : Index.result) ->
            Hash.add hash doc;
            Hash.add_float hash score)
          results
      done;
      Hash.add hash (Index.term_count index);
      Hash.add hash index.total_length;
      Hash.value hash)
