cask "lyricbar" do
  version "0.7.68"
  sha256 "bd1d9f5c014379412b32edf084239ea2902f384df83c0879e8609c0fea2eb1e0"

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
