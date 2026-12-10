cask "lyricbar" do
  version "0.7.3"
  sha256 "d4405fece7e5d2f68ae45658fed80f184984a84597946e5046183b5c2debe4dc"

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
