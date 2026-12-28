cask "lyricbar" do
  version "0.7.73"
  sha256 "279d5d45dcf5c5b16a0700ba3128f4adf5178317501bf2a2e6fd4de63faa3538"

  url "https://github.com/ethanyen-nthu/LyricBar/releases/download/v#{version}/LyricBar-#{version}.zip"
  name "LyricBar"
  desc "Synced lyrics for Spotify and Apple Music, floating on your Mac"
  homepage "https://github.com/ethanyen-nthu/LyricBar"

  livecheck do
    url :url
    strategy :github_latest
  end

  auto_updates true
  depends_on macos: ">= :ventura"

  app "LyricBar.app"

  zap trash: [
    "~/Library/Caches/LyricBar",
    "~/Library/Preferences/io.github.ethanyen-nthu.LyricBar.plist",
  ]
end
