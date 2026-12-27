cask "lyricbar" do
  version "0.7.71"
  sha256 "c25937361dfbf6f55d63da263de5ca00104e3086b1f6f48bc41daf6d8ff09ffe"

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
