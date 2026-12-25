module Main (main) where

import Control.Monad (foldM, replicateM)
import Control.Monad.State.Strict (State, evalState)
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.ByteString.Builder (toLazyByteString)
import Data.ByteString.Lazy qualified as Lazy
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.List.NonEmpty (NonEmpty (..))
import Data.Text (Text)
import Data.Text qualified as T
import Data.Vector (Vector, (!))
import Data.Vector qualified as V
import Data.Word (Word32)
import Engine
import Lib
import Lib.Pool (Screen (..), countries, makePool)
import Templates (templates)

now :: Int
now = 1_798_000_000

brands, weatherKinds, alerts, places, dishes, labels, products, teams :: [Text]
brands = ["Café \"Noir\"", "Ben & Søn's", "Fish <&> Chips", "Smørrebrød Hús", "Brød & Co", "L'Été"]
weatherKinds = ["sunny", "cloudy", "rain", "snow", "fog"]
alerts = ["", "", "Wind > 90 km/h", "Black ice: don't drive", "Heat & smog"]
places = ["Århus", "Köln", "Málaga", "Bath & Wells", "King's Lynn", "Tromsø", "Oslo S", "Paris-Est", "Gent"]
dishes = ["Flat white", "Mac & cheese", "Crème brûlée", "Shepherd's pie", "Soup \"du jour\"", "Rösti", "Bao <spicy>"]
labels = ["vegan", "gluten-free", "new!", "< 500 kcal"]
products = ["Umbrella", "Earbuds \"Pro\"", "Rain coat", "Men's boots", "Sun cream 50+", "Thermos & cup"]
teams = ["Malmö FF", "Brighton & Hove", "Queen's Park", "Atlético", "Brøndby", "Köln", "Ajax", "Cork City"]

-- Drawing a feed

pick :: [Text] -> State Rng Text
pick from = (from !!) <$> below (length from)

pickString :: [Text] -> State Rng Value
pickString from = String <$> pick from

-- | A number from the first up to, not including, that plus the second.
number :: Int -> Int -> State Rng Value
number from count = Number . (from +) <$> below count

-- | True once in so many times.
oneIn :: Int -> State Rng Bool
oneIn n = (== 0) <$> below n

-- | Draws the members in the order given.
object :: [(Text, State Rng Value)] -> State Rng Value
object members = Object . HashMap.fromList <$> traverse sequenceA members

-- | From the least number of items to that many more.
list :: Int -> Int -> State Rng Value -> State Rng Value
list least more item = do
  extra <- below (more + 1)
  List <$> replicateM (least + extra) item

drawFeed :: State Rng Value
drawFeed =
  object
    [ ("brand", pickString brands),
      ("now", number now 86_400),
      ( "weather",
        object
          [ ("kind", pickString weatherKinds),
            ("high", number (-5) 35),
            ("alert", pickString alerts),
            ("days", list 5 5 drawDay)
          ]
      ),
      ("departures", list 6 6 drawDeparture),
      ("menu", list 2 1 drawCourse),
      ("offers", list 4 5 drawOffer),
      ("fixtures", list 6 6 drawFixture)
    ]

drawDay, drawDeparture, drawCourse, drawDish, drawOffer, drawFixture :: State Rng Value
drawDay =
  object
    [ ("at", (\n -> Number (now + n * 86_400)) <$> below 10),
      ("kind", pickString weatherKinds),
      ("high", number (-5) 35),
      ("low", number (-15) 20),
      ("rain", (\a b -> Number (a * b)) <$> below 3 <*> below 20)
    ]
drawDeparture =
  object
    [ ("at", number now 7200),
      ("line", (\kind n -> String (T.unwords [kind, T.show (1 + n)])) <$> pick ["IC", "RE", "S"] <*> below 99),
      ("to", pickString places),
      ("via", list 0 3 (pickString places)),
      ("platform", number 1 24),
      ("delay", oneIn 3 >>= \isLate -> if isLate then number 0 40 else pure (Number 0))
    ]
drawCourse =
  object [("title", pickString ["Déjeuner", "Drinks", "Sweet & small"]), ("dishes", list 4 4 drawDish)]
drawDish =
  object
    [ ("name", pickString dishes),
      ("price", number 250 2500),
      ("hot", Flag <$> oneIn 4),
      ("labels", list 0 2 (pickString labels))
    ]
drawOffer =
  object
    [ ("sku", number 0 1_000_000),
      ("name", pickString products),
      ("price", number 99 150_000),
      ("was", (\has n -> Number (has * (150_000 + n))) <$> below 2 <*> below 100_000),
      ("left", oneIn 3 >>= \isLow -> if isLow then number 1 9 else pure (Number 0)),
      ("ends", number now 1_000_000)
    ]
drawFixture =
  object
    [ ("home", pickString teams),
      ("away", pickString teams),
      ("at", number now 86_400),
      ("live", Flag <$> oneIn 3),
      ("goals", number 0 5),
      ("against", number 0 5),
      ("minute", number 1 90),
      ("stake", number 0 2_000_000)
    ]

-- The iteration

screenScope :: Screen -> Value
screenScope s = Object (HashMap.singleton "screen" (Object (HashMap.fromList members)))
  where
    members =
      [ ("code", String s.code),
        ("name", String s.name),
        ("city", String s.city),
        ("venue", String s.venue),
        ("width", Number s.width),
        ("height", Number s.height),
        ("portrait", Flag (s.height > s.width)),
        ("tags", List (map String s.tags))
      ]

iteration :: Vector Screen -> [Text] -> (Hash -> ByteString -> Hash) -> State Rng Word32
iteration pool sources addHtml = do
  feeds <- HashMap.fromList <$> mapM (\country -> (country,) <$> drawFeed) (V.toList countries)
  hashValue <$> foldM (renderNext feeds) newHash [0 .. 3999]
  where
    parsed = V.fromList (map (either (error . T.unpack) id . parse) sources)
    renderNext :: HashMap Text Value -> Hash -> Int -> State Rng Hash
    renderNext feeds hash n = do
      screen <- (pool !) <$> below (V.length pool)
      let html = render (parsed ! (n `rem` V.length parsed)) (screenScope screen :| [feeds HashMap.! screen.country])
      pure $! addHtml hash (Lazy.toStrict (toLazyByteString html))

main :: IO ()
main = do
  input <- prepared (makePool 5000 1, templates)
  run $ \i -> do
    (pool, sources) <- opaque input
    let addHtml = if i `rem` 8 == 7 then addBytes else \hash html -> addInt hash (B.length html)
    pure (evalState (iteration pool sources addHtml) (newRng (fromIntegral i)))
