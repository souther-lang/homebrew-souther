class Souther < Formula
  desc "Small JVM language for building closed, executable business models"
  homepage "https://github.com/souther-lang/souther"
  # The release's own launcher with the jar appended, so what the JVM is started with (its stack, its
  # object layout, a UTF-8 locale where none is set) and the oldest Java that is let run it are the
  # build's, and stated nowhere here.
  url "https://github.com/souther-lang/souther/releases/download/v0.5.0/souther"
  sha256 "556cf2848bcc4e8ae545532d85070eb194b073d86a610134eb99c0f7417b9021"
  license "EPL-2.0"
  # The release candidates were given a scheme so that they would outrank the version they carried,
  # and a scheme cannot be given back: audit refuses a decrease, and an installed formula's own
  # scheme is what an upgrade is judged against.
  version_scheme 1

  bottle do
    root_url "https://github.com/souther-lang/homebrew-souther/releases/download/souther-0.5.0"
    sha256 cellar: :any_skip_relocation, arm64_tahoe:  "fe97227f3c3e15ad235a046080f573352ee40e10998d400c754a3023d3483ef4"
    sha256 cellar: :any_skip_relocation, x86_64_linux: "2c8f74a901ac455790c0e0757d5cc3f939d50287158116037c69f0067265341f"
  end

  depends_on "openjdk"

  def install
    chmod 0755, "souther"
    libexec.install "souther"
    # The launcher runs the Java JAVA_HOME names. That is the openjdk this formula depends on unless
    # the environment already names one, and the launcher refuses a Java older than the build needs.
    (bin/"souther").write_env_script libexec/"souther", Language::Java.overridable_java_home_env
  end

  test do
    (testpath/"hello.sou").write <<~SOU
      behavior greet : (name: String) -> String

      let greet (name) = String.append("Hello, ", name)
    SOU

    # As a user's shell runs it, with some other `java` first on PATH. brew test puts the
    # dependencies' bin on PATH, and macOS's /usr/bin/java runs the JAVA_HOME bin/souther sets, so
    # without that other `java` a launcher that runs whatever `java` PATH finds would pass here and
    # run the user's. It has to run the Java bin/souther names.
    (testpath/"other/java").write <<~SH
      #!/bin/sh
      echo "the java first on PATH was run" >&2
      exit 1
    SH
    chmod 0755, testpath/"other/java"
    with_env(PATH: "#{testpath}/other:/usr/bin:/bin", JAVA_HOME: nil) do
      assert_equal "\"Hello, world\"",
                   shell_output("#{bin}/souther run #{testpath}/hello.sou --input '\"world\"'").strip
    end
  end
end
