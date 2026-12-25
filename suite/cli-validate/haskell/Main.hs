module Main (main) where

import Control.Monad (foldM, forM_, unless, void, when)
import Control.Monad.Writer.Strict (Writer, listen, runWriter, tell)
import Data.Aeson (Key, Object, Value (..), eitherDecodeFileStrict)
import Data.Aeson.Key qualified as Key
import Data.Aeson.KeyMap qualified as KeyMap
import Data.Char (isAsciiLower, isDigit)
import Data.Foldable (toList)
import Data.List (sort)
import Data.Maybe (fromMaybe, mapMaybe)
import Data.Scientific (toBoundedInteger)
import Data.Set (Set)
import Data.Set qualified as Set
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.IO.Utf8 qualified as T
import Data.Text.Read qualified as T
import Data.Traversable (mapAccumM)
import System.Environment (getArgs)
import System.Exit (die)

currencies, countryCodes, venueNames :: [Text]
currencies = ["DKK", "EUR", "GBP", "NOK", "PLN", "SEK"]
countryCodes = ["BE", "DK", "ES", "FI", "GB", "IE", "NL", "NO", "PL", "SE"]
venueNames =
  [ "airport", "bus_shelter", "cinema", "gym", "mall", "metro",
    "office", "pub", "rail", "retail", "street", "supermarket"
  ]

campaignProperties :: [Key]
campaignProperties =
  [ "id", "advertiser", "start", "end", "budgetCents", "dailyCapCents",
    "maxCpmCents", "countries", "venues", "hours", "creatives"
  ]

data Campaign = Campaign
  { id :: Maybe Text,
    days :: Maybe Int,
    budgetCents :: Maybe Int,
    countries :: [Text],
    creatives :: [Text],
    isValid :: Bool
  }

data Finding = Finding {path :: Text, message :: Text}

data Findings = Findings {errors :: [Finding], warnings :: [Finding]}

instance Semigroup Findings where
  a <> b = Findings {errors = a.errors <> b.errors, warnings = a.warnings <> b.warnings}

instance Monoid Findings where
  mempty = Findings {errors = [], warnings = []}

-- | Reads values out of generic JSON. A value that is missing or wrong is reported and comes back as 'Nothing'.
type Check = Writer Findings

report, warn :: Text -> Text -> Check ()
report path message = tell Findings {errors = [Finding {path, message}], warnings = []}
warn path message = tell Findings {errors = [], warnings = [Finding {path, message}]}

failure :: Text -> Text -> Check (Maybe a)
failure path message = Nothing <$ report path message

(./) :: Text -> Key -> Text
path ./ key = path <> "." <> Key.toText key

at :: Text -> Int -> Text
at path i = T.concat [path, "[", T.show i, "]"]

quoted :: Text -> Text
quoted text = "\"" <> text <> "\""

readObject :: Maybe Value -> Text -> [Key] -> Check (Maybe Object)
readObject (Just (Object object)) path properties = do
  forM_ (filter (`notElem` properties) (KeyMap.keys object)) $ \key -> warn (path ./ key) "is not a known property"
  pure (Just object)
readObject _ path _ = failure path "must be an object"

readInteger :: Object -> Key -> Text -> Int -> Int -> Check (Maybe Int)
readInteger parent key path low high = case KeyMap.lookup key parent of
  Nothing -> failure (path ./ key) "is missing"
  Just (Number number) | Just n <- toBoundedInteger number -> inRange n
  Just _ -> failure (path ./ key) "must be a whole number"
  where
    inRange n
      | n < low || n > high =
          failure (path ./ key) (T.concat ["must be from ", T.show low, " to ", T.show high, ", not ", T.show n])
      | otherwise = pure (Just n)

readText :: Object -> Key -> Text -> Check (Maybe Text)
readText parent key path = case KeyMap.lookup key parent of
  Nothing -> failure (path ./ key) "is missing"
  Just (String text) | not (T.null text) -> pure (Just text)
  Just _ -> failure (path ./ key) "must be a text that is not empty"

-- | An id that should not be among those taken.
readId :: Object -> Text -> Set Text -> Check (Maybe Text)
readId parent path taken = readText parent "id" path >>= maybe (pure Nothing) check
  where
    check text
      | T.all isIdChar text = do
          when (Set.member text taken) $ report (path ./ "id") (quoted text <> " is taken")
          pure (Just text)
      | otherwise = failure (path ./ "id") "may only have a-z, 0-9 and hyphens"
    isIdChar c = isAsciiLower c || isDigit c || c == '-'

-- | Days since 1970-01-01.
readDate :: Object -> Key -> Text -> Check (Maybe Int)
readDate parent key path = readText parent key path >>= maybe (pure Nothing) check
  where
    check text = case parseDate text of
      Nothing -> failure (path ./ key) (quoted text <> " is not a date")
      day -> pure day

readValues :: Object -> Key -> Text -> Check [Value]
readValues parent key path = case KeyMap.lookup key parent of
  Just (Array values) | not (null values) -> pure (toList values)
  Just _ -> [] <$ report (path ./ key) "must be a list that is not empty"
  Nothing -> [] <$ report (path ./ key) "is missing"

-- | The entries of a list that are known, without repeats.
readNames :: Object -> Key -> Text -> (Text -> Bool) -> Check [Text]
readNames parent key path isKnown = do
  values <- readValues parent key path
  reverse <$> foldM add [] (zip [0 ..] values)
  where
    add names (i, value) = case value of
      String name
        | not (isKnown name) -> wrong (quoted name <> " is unknown")
        | name `elem` names -> wrong (quoted name <> " is there twice")
        | otherwise -> pure (name : names)
      _ -> wrong "must be a text"
      where
        wrong message = names <$ report ((path ./ key) `at` i) message

-- | Days since 1970-01-01, if it is a real date written as YYYY-MM-DD.
parseDate :: Text -> Maybe Int
parseDate text = case T.split (== '-') text of
  parts@[_, _, _]
    | map T.length parts == [4, 2, 2],
      Just [year, month, day] <- mapM wholeNumber parts,
      month >= 1 && month <= 12 && day >= 1 && day <= daysInMonth year month ->
        let past = year - 1
            leapDays = past `div` 4 - past `div` 100 + past `div` 400
         in Just (day - 1 + sum (map (daysInMonth year) [1 .. month - 1]) + past * 365 + leapDays - daysBefore1970)
  _ -> Nothing
  where
    daysBefore1970 = 719_162

wholeNumber :: Text -> Maybe Int
wholeNumber text = case T.decimal text of
  Right (n, "") -> Just n
  _ -> Nothing

daysInMonth :: Int -> Int -> Int
daysInMonth year month
  | month == 2 = if isLeap then 29 else 28
  | month `elem` [4, 6, 9, 11] = 30
  | otherwise = 31
  where
    isLeap = (year `rem` 4 == 0 && year `rem` 100 /= 0) || year `rem` 400 == 0

-- | The ids taken so far with this one, and the id.
readCreative :: Set Text -> (Text, Value) -> Check (Set Text, Maybe Text)
readCreative taken (path, value) = readObject (Just value) path ["id", "width", "height", "seconds"] >>= \case
  Nothing -> pure (taken, Nothing)
  Just creative -> do
    name <- readId creative path taken
    void (readInteger creative "width" path 1 7680)
    void (readInteger creative "height" path 1 7680)
    void (readInteger creative "seconds" path 5 60)
    pure (maybe taken (`Set.insert` taken) name, name)

-- | The ids taken so far with this one, and the campaign.
readCampaign :: Set Text -> Set Text -> (Text, Value) -> Check (Set Text, Campaign)
readCampaign creativeIds taken (path, value) = do
  (makeCampaign, found) <- listen (readObject (Just value) path campaignProperties >>= maybe (pure unread) readProperties)
  let campaign = makeCampaign (null found.errors)
  pure (maybe taken (`Set.insert` taken) campaign.id, campaign)
  where
    unread isValid =
      Campaign {id = Nothing, days = Nothing, budgetCents = Nothing, countries = [], creatives = [], isValid}
    readProperties campaign = do
      name <- readId campaign path taken
      void (readText campaign "advertiser" path)
      start <- readDate campaign "start" path
      end <- readDate campaign "end" path
      days <- case (start, end) of
        (Just from, Just to)
          | to < from -> failure (path ./ "end") "is before the start"
          | otherwise -> pure (Just (to - from + 1))
        _ -> pure Nothing
      budgetCents <- readInteger campaign "budgetCents" path 1 1_000_000_000
      dailyCapCents <- readInteger campaign "dailyCapCents" path 1 (fromMaybe 1_000_000_000 budgetCents)
      forM_ ((,,) <$> budgetCents <*> dailyCapCents <*> days) $ \(budget, dailyCap, count) ->
        when (dailyCap * count < budget) $
          warn (path ./ "dailyCapCents") $
            T.concat ["allows only ", formatCents (dailyCap * count), " of ", formatCents budget, " to be spent"]
      void (readInteger campaign "maxCpmCents" path 50 10_000)
      countries <- readNames campaign "countries" path (`elem` countryCodes)
      void (readNames campaign "venues" path (`elem` venueNames))
      let hoursPath = path ./ "hours"
      hours <- readObject (KeyMap.lookup "hours" campaign) hoursPath ["from", "to"]
      forM_ hours $ \object -> do
        from <- readInteger object "from" hoursPath 0 23
        readInteger object "to" hoursPath (fromMaybe 0 from + 1) 24
      creatives <- readNames campaign "creatives" path (`Set.member` creativeIds)
      pure (\isValid -> Campaign {id = name, days, budgetCents, countries, creatives, isValid})

formatCents :: Int -> Text
formatCents cents = T.concat [grouped (cents `quot` 100), ".", T.justifyRight 2 '0' (T.show (cents `rem` 100))]
  where
    grouped n
      | n < 1000 = T.show n
      | otherwise = T.concat [grouped (n `quot` 1000), ",", T.justifyRight 3 '0' (T.show (n `rem` 1000))]

formatFindings :: Text -> [Finding] -> [Text]
formatFindings title findings =
  [T.concat [title, " (", T.show (length findings), ")"]] ++ sort (map line findings) ++ [""]
  where
    line finding = T.concat ["  ", T.justifyLeft 32 ' ' finding.path, " ", finding.message]

formatRow :: Text -> Text -> Text -> Text -> Text -> Text
formatRow name days budget status countries =
  T.concat
    [ "  ",
      T.justifyLeft 24 ' ' name,
      " ",
      T.justifyRight 4 ' ' days,
      " ",
      T.justifyRight 14 ' ' budget,
      "  ",
      T.justifyLeft 10 ' ' status,
      "  ",
      countries
    ]

formatCampaign :: Campaign -> Text
formatCampaign campaign =
  formatRow
    (fromMaybe "-" campaign.id)
    (maybe "-" T.show campaign.days)
    (maybe "-" formatCents campaign.budgetCents)
    (if campaign.isValid then "ok" else "has errors")
    (T.unwords campaign.countries)

data Config = Config {currency :: Text, creativeCount :: Int, campaigns :: [Campaign]}

readConfig :: Value -> Check Config
readConfig config = do
  root <- fromMaybe KeyMap.empty <$> readObject (Just config) "config" ["version", "currency", "creatives", "campaigns"]
  void (readInteger root "version" "config" 1 1)
  currency <- readText root "currency" "config"
  forM_ currency $ \name ->
    unless (name `elem` currencies) $ report "config.currency" (quoted name <> " is unknown")

  creativeValues <- located "creatives" <$> readValues root "creatives" "config"
  (creativeIds, creatives) <- mapAccumM readCreative Set.empty creativeValues
  campaignValues <- located "campaigns" <$> readValues root "campaigns" "config"
  (_, campaigns) <- mapAccumM (readCampaign creativeIds) Set.empty campaignValues
  let used = Set.fromList (concatMap (.creatives) campaigns)
  forM_ (located "creatives" creatives) $ \(path, creative) ->
    forM_ creative $ \name ->
      unless (Set.member name used) $ warn path (quoted name <> " is not used")
  pure Config {currency = fromMaybe "" currency, creativeCount = length creatives, campaigns}
  where
    located path = zipWith (\i value -> (path `at` i, value)) [0 ..]

validate :: Value -> Text
validate value =
  T.unlines $
    [T.concat [T.show config.creativeCount, " creatives, ", campaignCount, " campaigns"], ""]
      ++ formatFindings "Errors" findings.errors
      ++ formatFindings "Warnings" findings.warnings
      ++ ["Campaigns", formatRow "id" "days" "budget" "status" "countries"]
      ++ map formatCampaign config.campaigns
      ++ ["", T.concat [T.show (length valid), " of ", campaignCount, " campaigns are ok, with a budget of ", total]]
  where
    (config, findings) = runWriter (readConfig value)
    valid = filter (.isValid) config.campaigns
    campaignCount = T.show (length config.campaigns)
    total = T.concat [formatCents (sum (mapMaybe (.budgetCents) valid)), " ", config.currency]

main :: IO ()
main = do
  args <- getArgs
  case args of
    path : _ -> eitherDecodeFileStrict path >>= either die pure >>= T.putStr . validate
    [] -> die "usage: cli-validate <file>"
