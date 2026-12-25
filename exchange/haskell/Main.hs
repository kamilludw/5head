module Main (main) where

import App (App (..), app)
import Data.Text qualified as T
import Data.Text.Encoding (encodeUtf8)
import Hasql.Connection.Settings (connectionString)
import Hasql.Pool qualified as Pool
import Hasql.Pool.Config qualified as Pool
import Network.Wai.Handler.Warp (run)
import Pqi.Ffi qualified as Libpq
import System.Environment (getEnv, lookupEnv)

main :: IO ()
main = do
  database <- connectionString . T.pack <$> getEnv "DATABASE_URL"
  poolSize <- maybe 16 read <$> lookupEnv "POOL_SIZE"
  secret <- encodeUtf8 . T.pack <$> getEnv "AUTH_SECRET"
  port <- maybe 8080 read <$> lookupEnv "PORT"
  pool <- Pool.acquire Libpq.adapter (Pool.settings [Pool.size poolSize, Pool.staticConnectionSettings database])
  run port (app App {pool, secret})
