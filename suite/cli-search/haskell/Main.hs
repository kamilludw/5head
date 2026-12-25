module Main (main) where

import Control.Monad (foldM)
import Data.ByteString (ByteString)
import Data.ByteString qualified as B
import Data.Char (isAsciiLower, isAsciiUpper, isDigit)
import Data.List (isPrefixOf, sort)
import Data.Text (Text)
import Data.Text qualified as T
import Data.Text.Encoding (decodeUtf8')
import Data.Text.IO.Utf8 qualified as T
import Data.Vector.Unboxed (Vector)
import Data.Vector.Unboxed qualified as U
import System.Directory (doesDirectoryExist, listDirectory)
import System.Environment (getArgs)
import System.Exit (die)
import System.FilePath ((</>))

wanted :: [Text]
wanted = ["battery", "error", "offline", "overheated", "reboot", "retry", "signature", "timeout"]

data Search = Search
  { -- | The last one first.
    found :: [Text],
    -- | How often each word occurs, and in how many files.
    times :: Vector Int,
    files :: Vector Int,
    searched :: Int,
    binary :: Int
  }

-- | The paths below the directory, with @/@ between names, in no particular order.
listFiles :: FilePath -> IO [FilePath]
listFiles directory = do
  names <- listDirectory directory
  concat <$> mapM below (filter (not . isPrefixOf ".") names)
  where
    below name = do
      isDirectory <- doesDirectoryExist (directory </> name)
      if isDirectory
        then map (\path -> name <> "/" <> path) <$> listFiles (directory </> name)
        else pure [name]

-- | Whether it is an ASCII letter, a digit or an underscore.
isWordChar :: Char -> Bool
isWordChar c = isAsciiLower c || isAsciiUpper c || isDigit c || c == '_'

-- | How often the word stands alone in the line.
countWord :: Text -> Text -> Int
countWord line word = length (filter standsAlone (T.breakOnAll word line))
  where
    standsAlone (before, rest) =
      not (any (isWordChar . snd) (T.unsnoc before) || any (isWordChar . fst) (T.uncons (T.drop (T.length word) rest)))

addFile :: Search -> FilePath -> ByteString -> Either String Search
addFile search path content
  | B.elem 0 content = Right search {binary = search.binary + 1}
  | otherwise = case decodeUtf8' content of
      Left problem -> Left (path <> ": " <> show problem)
      Right text -> Right (addText search (T.pack path) text)

addText :: Search -> Text -> Text -> Search
addText search path text =
  search
    { found = foldl' addLine search.found hits,
      times = U.zipWith (+) search.times inFile,
      files = U.zipWith (+) search.files (U.map (min 1) inFile),
      searched = search.searched + 1
    }
  where
    hits =
      [ (n, line, inLine)
      | (n, line) <- zip [1 :: Int ..] (T.lines text),
        let inLine = U.fromList (map (countWord line) wanted),
        U.any (> 0) inLine
      ]
    inFile = foldl' (\sums (_, _, inLine) -> U.zipWith (+) sums inLine) (U.map (const 0) search.times) hits
    addLine before (n, line, _) = let !entry = T.concat [path, ":", T.show n, ": ", line] in entry : before

report :: Search -> Text
report search = T.unlines (reverse search.found ++ [""] ++ counts ++ [totals])
  where
    counts = zipWith3 count wanted (U.toList search.times) (U.toList search.files)
    count word n inFiles =
      T.concat [T.justifyLeft 10 ' ' word, " ", T.justifyRight 6 ' ' (T.show n), " times in ", T.show inFiles, " files"]
    totals =
      T.concat
        [ T.show search.searched,
          " files searched, ",
          T.show search.binary,
          " binary, ",
          T.show (length search.found),
          " lines found"
        ]

searchTree :: FilePath -> IO Search
searchTree root = do
  paths <- sort <$> listFiles root
  foldM addPath Search {found = [], times = none, files = none, searched = 0, binary = 0} paths
  where
    none = U.fromList (map (const 0) wanted)
    addPath search path = B.readFile (root </> path) >>= either die pure . addFile search path

main :: IO ()
main = do
  args <- getArgs
  case args of
    root : _ -> searchTree root >>= T.putStr . report
    [] -> die "usage: cli-search <directory>"
