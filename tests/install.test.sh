#!/usr/bin/env bash
# Tests install.sh offline: it runs the real script with stand-in `uname` and `curl` first on PATH, so each
# platform's download and install can be checked on any machine, with no network. Run: tests/install.test.sh
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# The stand-ins call real programs by full path, resolved here, never through PATH.
real_cp=$(command -v cp)
real_uname=$(command -v uname)
real_sed=$(command -v sed)
real_unzip=$(command -v unzip)
real_sh=$(command -v sh)

mkdir -p "$work/fakes" "$work/fixture" "$work/tools" "$work/powershell"

# A PATH with the tools install.sh uses, but no unzip, for the tests of a machine without it.
for tool in tr grep sed mktemp rm install cat; do
  ln -s "$(command -v "$tool")" "$work/tools/$tool"
done
printf '#!/bin/sh\necho fake turbot\n' >"$work/fixture/turbot"
cp "$work/fixture/turbot" "$work/fixture/turbot.exe"
chmod +x "$work/fixture/turbot" "$work/fixture/turbot.exe"
(cd "$work/fixture" && zip -q "$work/fixture.zip" turbot turbot.exe)

# uname answers -s and -m from FAKE_OS and FAKE_ARCH.
cat >"$work/fakes/uname" <<EOF
#!/bin/sh
case "\$1" in
  -s) echo "\$FAKE_OS" ;;
  -m) echo "\$FAKE_ARCH" ;;
  *) exec "$real_uname" "\$@" ;;
esac
EOF

# curl logs each URL to FAKE_LOG, answers the latest-release lookup with v9.9.9, and serves the fixture zip
# for an archive named in FAKE_AVAILABLE. Anything else fails as a 404 does under --fail.
cat >"$work/fakes/curl" <<EOF
#!/bin/sh
out=""
url=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    --output|-o) out="\$2"; shift 2 ;;
    -*) shift ;;
    *) url="\$1"; shift ;;
  esac
done
echo "\$url" >>"\$FAKE_LOG"
case "\$url" in
  */releases/latest) echo '  "tag_name": "v9.9.9",'; exit 0 ;;
esac
for archive in \$FAKE_AVAILABLE; do
  case "\$url" in
    */"\$archive") "$real_cp" "$work/fixture.zip" "\$out"; exit 0 ;;
  esac
done
exit 22
EOF
chmod +x "$work/fakes/uname" "$work/fakes/curl"

# powershell.exe runs the Expand-Archive that install.sh asks for with the real unzip, and logs the archive
# to FAKE_LOG.ps. cygpath -w hands the path back unchanged.
cat >"$work/powershell/powershell.exe" <<EOF
#!/bin/sh
cmd=""
while [ \$# -gt 0 ]; do
  case "\$1" in
    -Command) cmd="\$2"; shift 2 ;;
    *) shift ;;
  esac
done
zip=\$(printf '%s\n' "\$cmd" | "$real_sed" -n "s/.*-LiteralPath '\([^']*\)'.*/\1/p")
dest=\$(printf '%s\n' "\$cmd" | "$real_sed" -n "s/.*-DestinationPath '\([^']*\)'.*/\1/p")
echo "\$zip" >>"\$FAKE_LOG.ps"
exec "$real_unzip" -q "\$zip" -d "\$dest"
EOF
cat >"$work/powershell/cygpath" <<'EOF'
#!/bin/sh
[ "$1" = "-w" ] && shift
echo "$1"
EOF
chmod +x "$work/powershell/powershell.exe" "$work/powershell/cygpath"

# run <os> <arch> <available archives> [install.sh args...]: sets status, out (stdout and stderr), urls,
# powershell (the archives the stand-in PowerShell extracted) and bindir. RUN_PATH, when set, replaces
# the PATH after the stand-ins.
run=0
run() {
  local os="$1" arch="$2" available="$3"
  shift 3
  run=$((run + 1))
  bindir="$work/bin-$run"
  local log="$work/curl-$run.log"
  : >"$log"
  : >"$log.ps"
  out=$(PATH="$work/fakes:${RUN_PATH:-$PATH}" FAKE_OS="$os" FAKE_ARCH="$arch" FAKE_AVAILABLE="$available" \
    FAKE_LOG="$log" "$real_sh" "$root/install.sh" -b "$bindir" "$@" 2>&1)
  status=$?
  urls=$(cat "$log")
  powershell=$(cat "$log.ps")
}

failures=0
fail() {
  echo "FAIL $1"
  echo "  status: $status"
  echo "  output: $out"
  echo "  urls: $urls"
  failures=$((failures + 1))
}
ok() { echo "ok   $1"; }

base="https://github.com/turbot/guardrails-cli/releases/download"

# installs <name> <os> <arch> <archive> <installed binary>: the platform downloads its archive and installs.
installs() {
  local name="$1" os="$2" arch="$3" archive="$4" binary="$5"
  run "$os" "$arch" "$archive" v9.9.9
  if [[ "$status" == 0 && "$urls" == "$base/v9.9.9/$archive" && -x "$bindir/$binary" ]]; then
    ok "$name"
  else
    fail "$name"
  fi
}

installs "macOS on Apple Silicon installs the arm64 build" Darwin arm64 turbot_cli_9.9.9_darwin_arm64.zip turbot
installs "macOS on Intel installs the amd64 build" Darwin x86_64 turbot_cli_9.9.9_darwin_amd64.zip turbot
installs "Linux on x86_64 installs the amd64 build" Linux x86_64 turbot_cli_9.9.9_linux_amd64.zip turbot
installs "Linux on aarch64 installs the arm64 build" Linux aarch64 turbot_cli_9.9.9_linux_arm64.zip turbot
installs "Windows under Git Bash installs turbot.exe" MINGW64_NT-10.0-26100 x86_64 \
  turbot_cli_9.9.9_windows_amd64.zip turbot.exe

run Darwin arm64 "turbot_cli_9.9.9_darwin_arm64.zip" v9.9.9
if [[ "$out" != *Rosetta* ]]; then ok "macOS on Apple Silicon no longer mentions Rosetta"; else fail "macOS on Apple Silicon no longer mentions Rosetta"; fi

run Linux x86_64 "turbot_cli_1.2.3_linux_amd64.zip" 1.2.3
if [[ "$status" == 0 && "$urls" == "$base/v1.2.3/turbot_cli_1.2.3_linux_amd64.zip" ]]; then
  ok "a version without a leading v is fetched from its v tag"
else
  fail "a version without a leading v is fetched from its v tag"
fi

run Linux x86_64 "turbot_cli_9.9.9_linux_amd64.zip"
if [[ "$status" == 0 && "$(head -n 1 <<<"$urls")" == */releases/latest && "$(tail -n 1 <<<"$urls")" == "$base/v9.9.9/turbot_cli_9.9.9_linux_amd64.zip" ]]; then
  ok "no version installs the latest release"
else
  fail "no version installs the latest release"
fi

run Linux aarch64 "" v9.9.9
if [[ "$status" != 0 && "$out" == *"this release may have no linux/arm64 build"* && ! -e "$bindir/turbot" ]]; then
  ok "a release without the platform's build fails, naming the platform, and installs nothing"
else
  fail "a release without the platform's build fails, naming the platform, and installs nothing"
fi

run MINGW64_NT-10.0-26100 aarch64 "" v9.9.9
if [[ "$status" != 0 && "$out" == *"not supported on Windows"* && -z "$urls" ]]; then
  ok "Windows on arm64 fails before downloading"
else
  fail "Windows on arm64 fails before downloading"
fi

run FreeBSD x86_64 "" v9.9.9
if [[ "$status" != 0 && "$out" == *"Unsupported operating system 'freebsd'"* && -z "$urls" ]]; then
  ok "an unknown operating system fails"
else
  fail "an unknown operating system fails"
fi

run Linux i686 "" v9.9.9
if [[ "$status" != 0 && "$out" == *"Unsupported architecture 'i686'"* && -z "$urls" ]]; then
  ok "an unknown architecture fails"
else
  fail "an unknown architecture fails"
fi

run Linux x86_64 "" -b
if [[ "$status" != 0 && "$out" == *"-b requires a directory argument"* && -z "$urls" ]]; then
  ok "-b without a directory fails"
else
  fail "-b without a directory fails"
fi

run Linux x86_64 "" --help
if [[ "$status" == 0 && "$out" == *"Usage:"* && -z "$urls" ]]; then
  ok "--help prints the usage and succeeds"
else
  fail "--help prints the usage and succeeds"
fi

RUN_PATH="$work/powershell:$work/tools" run MINGW64_NT-10.0-26100 x86_64 turbot_cli_9.9.9_windows_amd64.zip v9.9.9
if [[ "$status" == 0 && "$powershell" == *turbot_cli_9.9.9_windows_amd64.zip && -x "$bindir/turbot.exe" ]]; then
  ok "Windows without unzip extracts with PowerShell"
else
  fail "Windows without unzip extracts with PowerShell"
fi

RUN_PATH="$work/tools" run MINGW64_NT-10.0-26100 x86_64 turbot_cli_9.9.9_windows_amd64.zip v9.9.9
if [[ "$status" != 0 && "$out" == *"'unzip' or PowerShell is required"* && -z "$urls" ]]; then
  ok "Windows without unzip or PowerShell fails before downloading"
else
  fail "Windows without unzip or PowerShell fails before downloading"
fi

RUN_PATH="$work/powershell:$work/tools" run Linux x86_64 turbot_cli_9.9.9_linux_amd64.zip v9.9.9
if [[ "$status" != 0 && "$out" == *"'unzip' is required"* && -z "$urls" && -z "$powershell" ]]; then
  ok "Linux without unzip fails before downloading, even with PowerShell installed"
else
  fail "Linux without unzip fails before downloading, even with PowerShell installed"
fi

if [[ "$failures" -gt 0 ]]; then
  echo "$failures failed"
  exit 1
fi
echo "all passed"
