{-# LANGUAGE DerivingVia #-}

-- | The little that the three services share.
module Web (json, ok, badRequest, notFound, readJson, fallback, serve) where

import Data.Aeson (FromJSON, ToJSON, decode, encode)
import Data.ByteString.Char8 qualified as BC
import Data.ByteString.Lazy qualified as L
import Data.Text (Text)
import GHC.Generics (Generic, Generically (..))
import Network.HTTP.Types (Status, hContentLength, hContentType, status200, status400, status404)
import Network.Wai (Application, Request (..), Response, responseLBS, strictRequestBody)
import Network.Wai.Handler.Warp (Settings, runSettings, setPort)
import System.Environment (lookupEnv)

newtype Error = Error {error :: Text}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Error

newtype Ok = Ok {ok :: Bool}
  deriving stock (Generic)
  deriving (ToJSON) via Generically Ok

-- | With its length, as the other runtimes send it. Warp would send it in chunks.
json :: (ToJSON a) => Status -> a -> Response
json status value = responseLBS status headers body
  where
    body = encode value
    headers = [(hContentType, "application/json"), (hContentLength, BC.pack (show (L.length body)))]

ok, badRequest, notFound :: Response
ok = json status200 (Ok True)
badRequest = json status400 (Error "bad_request")
notFound = json status404 (Error "not_found")

-- | Nothing if the body isn't JSON of that shape.
readJson :: (FromJSON a) => Request -> IO (Maybe a)
readJson request = decode <$> strictRequestBody request

-- | Answers /healthz and unknown routes.
fallback :: Application
fallback request respond = respond $ case (request.requestMethod, request.pathInfo) of
  ("GET", ["healthz"]) -> ok
  _ -> notFound

-- | Serves on @PORT@.
serve :: Settings -> Application -> IO ()
serve settings app = do
  port <- maybe 8080 read <$> lookupEnv "PORT"
  runSettings (setPort port settings) app
