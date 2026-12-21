class Souther < Formula
  desc "Small JVM language for building closed, executable business models"
  homepage "https://github.com/souther-lang/souther"
  url "https://github.com/souther-lang/souther/releases/download/v0.5.1/souther.jar"
  sha256 "3166d8e2887e6b78265917cd9b62e6fd5bdcbbf2690714662a12c06ead5c53a3"
  license "EPL-2.0"
  # The release candidates were given a scheme so that they would outrank the version they carried,
  # and a scheme cannot be given back: audit refuses a decrease, and an installed formula's own
  # scheme is what an upgrade is judged against.
  version_scheme 1

  bottle do
    root_url "https://github.com/souther-lang/homebrew-souther/releases/download/souther-0.5.1"
    sha256 cellar: :any_skip_relocation, arm64_tahoe:  "f91a0f8b45b03d90145c4a8bdb13123829a9312bf7f1130f6ab0e460c4437338"
    sha256 cellar: :any_skip_relocation, x86_64_linux: "a1f863e6ccca2ac858a39eb3d93799439c0770a0d70f0d8d6e5c554c8a49f954"
  end

  depends_on "openjdk"

  def install
    libexec.install "souther.jar"
    bin.write_jar_script libexec/"souther.jar", "souther", "-Xss4m", java_version: "25+"
  end

  test do
    (testpath/"hello.sou").write <<~SOU
      behavior greet : (name: String) -> String

      let greet (name) = String.append("Hello, ", name)
    SOU

    assert_equal "\"Hello, world\"",
                 shell_output("#{bin}/souther run #{testpath}/hello.sou --input '\"world\"'").strip
  end
end
