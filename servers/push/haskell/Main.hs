module Main (main) where

import Control.Concurrent (MVar, ThreadId, killThread, myThreadId, newMVar, withMVar)
import Control.Concurrent.Async (race_)
import Control.Concurrent.STM
import Control.Exception (bracket, handle)
import Control.Monad (forM_, forever, unless)
import Data.ByteString.Builder (lazyByteString)
import Data.ByteString.Lazy (ByteString)
import Data.Map.Strict (Map)
import Data.Map.Strict qualified as Map
import Data.Maybe (fromMaybe)
import Network.HTTP.Types (hCacheControl, hContentType, status200)
import Network.Wai (Application, Request (..), Response, responseStream, strictRequestBody)
import Network.Wai.Handler.Warp (defaultSettings, setTimeout)
import Network.Wai.Handler.WebSockets (websocketsApp)
import Network.WebSockets (ConnectionException, ServerApp, acceptRequest, defaultConnectionOptions, receiveData, sendTextData)
import Numeric.Natural (Natural)
import Web

-- | How many messages a slow client may fall behind before it is dropped.
queueLength :: Natural
queueLength = 16

type Queue = TBQueue ByteString

data Hub = Hub
  { -- | Every client is known by the thread that serves it.
    clients :: TVar (Map ThreadId Queue),
    -- | Held during a broadcast, so that all clients get the messages in the same order.
    turn :: MVar ()
  }

-- | Runs the action with a queue that gets every broadcast as long as it lasts.
withQueue :: Hub -> (Queue -> IO ()) -> IO ()
withQueue hub action = do
  thread <- myThreadId
  queue <- newTBQueueIO queueLength
  bracket
    (atomically (modifyTVar' hub.clients (Map.insert thread queue)))
    (\() -> atomically (modifyTVar' hub.clients (Map.delete thread)))
    (\() -> action queue)

broadcast :: Hub -> ByteString -> IO ()
broadcast hub message = withMVar hub.turn $ \() -> do
  clients <- readTVarIO hub.clients
  forM_ (Map.toList clients) $ \(thread, queue) -> do
    accepted <- atomically ((True <$ writeTBQueue queue message) `orElse` pure False)
    unless accepted (killThread thread)

serveSocket :: Hub -> ServerApp
serveSocket hub pending = do
  socket <- acceptRequest pending
  withQueue hub $ \queue ->
    handle (\(_ :: ConnectionException) -> pure ()) $
      race_
        (forever (receiveData socket >>= atomically . writeTBQueue queue))
        (forever (atomically (readTBQueue queue) >>= sendTextData socket))

events :: Hub -> Response
events hub = responseStream status200 headers $ \write flush ->
  withQueue hub $ \queue -> do
    flush
    forever $ do
      message <- atomically (readTBQueue queue)
      write ("data: " <> lazyByteString message <> "\n\n")
      flush
  where
    headers = [(hContentType, "text/event-stream"), (hCacheControl, "no-cache")]

app :: Hub -> Application
app hub request respond = case (request.requestMethod, request.pathInfo) of
  ("GET", ["ws"]) ->
    respond (fromMaybe badRequest (websocketsApp defaultConnectionOptions (serveSocket hub) request))
  ("GET", ["events"]) -> respond (events hub)
  ("POST", ["broadcast"]) -> do
    strictRequestBody request >>= broadcast hub
    respond ok
  _ -> fallback request respond

main :: IO ()
main = do
  hub <- Hub <$> newTVarIO Map.empty <*> newMVar ()
  -- Warp closes a WebSocket after 30 quiet seconds; the other runtimes have no such limit.
  serve (setTimeout 0 defaultSettings) (app hub)
