{ runCommandCC, rustc, s6, runtime, logDir }:
runCommandCC "unit-log" {
  nativeBuildInputs = [ rustc ];
  UNIT_RUNTIME = "${runtime}/bin/unit-runtime";
  LOG_DIR = logDir;
  S6_LOG = "${s6}/bin/s6-log";
  CONSOLE_LOG = "/etc/units/console-log";
} ''
  mkdir -p "$out/bin"
  rustc --edition 2021 -O -C strip=symbols --crate-name unit_log \
    ${./unit-log.rs} -o "$out/bin/unit-log"
''
