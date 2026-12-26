let capacity = 400_000
let keys = 1_000_000.

type profile = { segments : int array; bid_cents : int; seen_at : int }

let draw_key rng =
  let u = Rng.float rng in
  Float.to_int (u *. u *. keys)

let draw_profile rng now =
  let count = Rng.below rng 4 + 2 in
  let segments = Array.init count (fun _ -> Rng.below rng 5000) in
  { segments; bid_cents = Rng.below rng 2000; seen_at = now }

let put_new cache rng key now =
  let profile = draw_profile rng now in
  Cache.put cache key profile ~expires_at:(now + 50_000 + Rng.below rng 1_000_000)

let hash_profile hash profile =
  Hash.add hash profile.bid_cents;
  Hash.add hash profile.seen_at;
  Array.iter (Hash.add hash) profile.segments

let () =
  let cache = Cache.create capacity in
  let now = ref 0 in
  let setup = Rng.create 1 in
  for _ = 1 to 600_000 do
    incr now;
    let key = draw_key setup in
    put_new cache setup key !now
  done;

  Bench.run (fun i ->
      let rng = Rng.create (i + 100) in
      let hash = Hash.create () in
      for n = 1 to 100_000 do
        incr now;
        let key = draw_key rng in
        let kind = Rng.below rng 20 in
        if kind < 14 then
          match Cache.get cache key ~now:!now with
          | Some profile -> hash_profile hash profile
          | None -> put_new cache rng key !now
        else if kind < 19 then put_new cache rng key !now
        else Cache.delete cache key;
        if n mod 10_000 = 0 then Cache.sweep cache ~now:!now ~limit:5000
      done;
      List.iter (Hash.add hash) [ Cache.length cache; cache.hits; cache.misses; cache.expired; cache.evicted ];
      List.iter (Hash.add hash) (Cache.newest_keys cache 1000);
      Hash.value hash)
