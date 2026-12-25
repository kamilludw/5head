module Ad
  ( Ad (..),
    Body (..),
    Inline (..),
    Linear (..),
    Tracking (..),
    Media (..),
    writeDocument,
    readDocument,
  )
where

import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Read (decimal)
import Xml

data Tracking = Tracking {event :: Text, url :: Text}

data Media = Media
  { kind :: Text,
    streaming :: Bool,
    width :: Int,
    height :: Int,
    bitrate :: Int,
    url :: Text
  }

-- | A wrapper's has trackings only.
data Linear = Linear {seconds :: Int, clickThrough :: Text, trackings :: [Tracking], media :: [Media]}

data Inline = Inline {title :: Text, advertiser :: Text, priceCents :: Int}

data Body
  = -- | The URL of the next document, and whether that may be a wrapper too.
    Wrapper Text Bool
  | InLine Inline

data Ad = Ad
  { id :: Text,
    system :: Text,
    errors :: [Text],
    impressions :: [Text],
    linear :: Linear,
    body :: Body
  }

-- Writing

-- | Without an ad the document is an empty response.
writeDocument :: Style -> Maybe Ad -> Text
writeDocument style ad = document style (nested "VAST" [("version", "4.2")] (maybe [] writeAd ad))

writeAd :: Ad -> [Markup]
writeAd ad = [raw (T.concat ["<!-- <Ad> \"", ad.id, "\" -->"]), nested "Ad" [("id", ad.id)] [content]]
  where
    shared = element "AdSystem" [] ad.system : errors ++ impressions
    errors = map (urlElement "Error" []) ad.errors
    impressions = map (urlElement "Impression" []) ad.impressions
    content = case ad.body of
      Wrapper next mayFollow ->
        nested "Wrapper" [("followAdditionalWrappers", if mayFollow then "true" else "false")] $
          shared ++ [urlElement "VASTAdTagURI" [] next, writeLinear ad.linear False]
      InLine inline ->
        nested "InLine" [] $
          shared
            ++ [ element "AdTitle" [] inline.title,
                 element "Advertiser" [] inline.advertiser,
                 element "Pricing" [("model", "CPM")] (writePrice inline.priceCents),
                 writeLinear ad.linear True,
                 extensions
               ]

writeLinear :: Linear -> Bool -> Markup
writeLinear linear isInline = nested "Creatives" [] [nested "Creative" [] [nested "Linear" [] parts]]
  where
    parts = if isInline then [duration, trackingEvents, clicks, files] else [trackingEvents]
    duration = element "Duration" [] (writeDuration linear.seconds)
    trackingEvents = nested "TrackingEvents" [] (map writeTracking linear.trackings)
    writeTracking Tracking {event, url} = urlElement "Tracking" [("event", event)] url
    clicks = nested "VideoClicks" [] [urlElement "ClickThrough" [] linear.clickThrough]
    files = nested "MediaFiles" [] (map writeMedia linear.media)

writeMedia :: Media -> Markup
writeMedia Media {kind, streaming, width, height, bitrate, url} = urlElement "MediaFile" attributes url
  where
    attributes =
      [ ("delivery", if streaming then "streaming" else "progressive"),
        ("type", kind),
        ("width", T.show width),
        ("height", T.show height),
        ("bitrate", T.show bitrate)
      ]

twoDigits :: Int -> Text
twoDigits = T.justifyRight 2 '0' . T.show

writePrice :: Int -> Text
writePrice cents = T.concat [T.show (cents `quot` 100), ".", twoDigits (cents `rem` 100)]

writeDuration :: Int -> Text
writeDuration seconds =
  T.intercalate ":" (map twoDigits [seconds `quot` 3600, seconds `quot` 60 `rem` 60, seconds `rem` 60])

extensions :: Markup
extensions =
  nested
    "Extensions"
    []
    [ raw "<Extension type='notes'><!-- none of this is known --><Note priority='low' text='a > b'/>",
      raw "<Rules><Rule>1 &lt; 2</Rule><Rule/></Rules></Extension>"
    ]

-- Reading

-- | Nothing if there is no ad.
readDocument :: Text -> Either XmlError (Maybe Ad)
readDocument = runReader (foldChildren (\ad _ -> foldChildren readRoot ad) Nothing)
  where
    readRoot ad tag
      | tag.name == "Ad" = attribute "id" tag >>= readAd
      | otherwise = ad <$ skip

readAd :: Text -> XmlReader (Maybe Ad)
readAd id' = foldChildren step Nothing
  where
    step ad tag = case tag.name of
      "Wrapper" -> do
        mayFollow <- (== "true") <$> attribute "followAdditionalWrappers" tag
        Just <$> readBody id' (Wrapper "" mayFollow)
      "InLine" -> Just <$> readBody id' (InLine Inline {title = "", advertiser = "", priceCents = 0})
      _ -> ad <$ skip

readBody :: Text -> Body -> XmlReader Ad
readBody id' body = inOrder <$> foldChildren step empty
  where
    empty = Ad {id = id', system = "", errors = [], impressions = [], linear = noLinear, body}
    noLinear = Linear {seconds = 0, clickThrough = "", trackings = [], media = []}
    -- The lists grow at the front.
    step ad tag = case (tag.name, ad.body) of
      ("AdSystem", _) -> (\system -> ad {system}) <$> readText
      ("Error", _) -> (\url -> ad {errors = url : ad.errors}) <$> readText
      ("Impression", _) -> (\url -> ad {impressions = url : ad.impressions}) <$> readText
      ("Creatives", _) -> (\linear -> ad {linear}) <$> readLinear ad.linear
      ("VASTAdTagURI", Wrapper _ mayFollow) -> (\next -> ad {body = Wrapper next mayFollow}) <$> readText
      ("AdTitle", InLine inline) -> (\title -> ad {body = InLine inline {title}}) <$> readText
      ("Advertiser", InLine inline) -> (\advertiser -> ad {body = InLine inline {advertiser}}) <$> readText
      ("Pricing", InLine inline) -> (\priceCents -> ad {body = InLine inline {priceCents}}) <$> readPrice
      _ -> ad <$ skip
    inOrder ad =
      ad
        { errors = reverse ad.errors,
          impressions = reverse ad.impressions,
          linear = ad.linear {trackings = reverse ad.linear.trackings, media = reverse ad.linear.media}
        }

-- | Reads the rest of the open element, and what is in the containers below it.
readLinear :: Linear -> XmlReader Linear
readLinear = foldChildren step
  where
    step linear tag = case tag.name of
      "Duration" -> (\seconds -> linear {seconds}) <$> readDuration
      "ClickThrough" -> (\clickThrough -> linear {clickThrough}) <$> readText
      "Tracking" -> do
        event <- attribute "event" tag
        url <- readText
        pure linear {trackings = Tracking {event, url} : linear.trackings}
      "MediaFile" -> (\file -> linear {media = file : linear.media}) <$> readMedia tag
      name
        | name `elem` ["Creative", "Linear", "TrackingEvents", "VideoClicks", "MediaFiles"] -> readLinear linear
        | otherwise -> linear <$ skip

readMedia :: Tag -> XmlReader Media
readMedia tag = do
  kind <- attribute "type" tag
  streaming <- (== "streaming") <$> attribute "delivery" tag
  width <- attribute "width" tag >>= toWhole
  height <- attribute "height" tag >>= toWhole
  bitrate <- attribute "bitrate" tag >>= toWhole
  url <- readText
  pure Media {kind, streaming, width, height, bitrate, url}

toWhole :: Text -> XmlReader Int
toWhole digits = case decimal digits of
  Right (n, "") -> pure n
  _ -> failWith Value

readPrice :: XmlReader Int
readPrice =
  T.splitOn "." <$> readText >>= \case
    [whole, cents] | T.length cents == 2 -> (\a b -> a * 100 + b) <$> toWhole whole <*> toWhole cents
    _ -> failWith Value

readDuration :: XmlReader Int
readDuration =
  T.splitOn ":" <$> readText >>= \case
    [hours, minutes, seconds] -> foldl' (\total n -> total * 60 + n) 0 <$> mapM toWhole [hours, minutes, seconds]
    _ -> failWith Value
