{-# LANGUAGE DerivingVia #-}

module Main (main) where

import Data.Aeson (FromJSON, ToJSON)
import Data.HashMap.Strict (HashMap)
import Data.HashMap.Strict qualified as HashMap
import Data.IORef (IORef, atomicModifyIORef', newIORef, readIORef)
import Data.Text (Text)
import GHC.Generics (Generic, Generically (..))
import Network.HTTP.Types (status200)
import Network.Wai (Application, Request (..))
import Network.Wai.Handler.Warp (defaultSettings)
import Web

data Entry = Entry {key :: Text, value :: Text, version :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Entry

newtype Write = Write {value :: Text}
  deriving stock (Generic)
  deriving (FromJSON) via Generically Write

data Written = Written {key :: Text, version :: Int}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Written

type Entries = IORef (HashMap Text Entry)

write :: Entries -> Text -> Text -> IO Written
write entries key value = atomicModifyIORef' entries $ \old ->
  let version = maybe 1 (\entry -> entry.version + 1) (HashMap.lookup key old)
   in (HashMap.insert key Entry {key, value, version} old, Written {key, version})

app :: Entries -> Application
app entries request respond = case (request.requestMethod, request.pathInfo) of
  ("GET", ["kv", key]) -> do
    found <- HashMap.lookup key <$> readIORef entries
    respond (maybe notFound (json status200) found)
  ("PUT", ["kv", key]) ->
    readJson request >>= \case
      Nothing -> respond badRequest
      Just Write {value} -> write entries key value >>= respond . json status200
  _ -> fallback request respond

main :: IO ()
main = newIORef HashMap.empty >>= serve defaultSettings . app
