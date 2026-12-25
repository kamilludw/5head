module Main (main) where

import GHC.IO.Encoding (getFileSystemEncoding)
import System.Environment (getArgs)
import System.Exit (die)
import System.IO (hSetEncoding, stdout)

main :: IO ()
main = do
  -- The one that arguments are read with, so that a name comes out as it went in, whatever the locale.
  getFileSystemEncoding >>= hSetEncoding stdout
  args <- getArgs
  case args of
    who : _ -> putStrLn ("hello " <> who)
    [] -> die "usage: cli-hello <name>"
