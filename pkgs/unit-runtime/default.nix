# The program every compiled unit runs through; see unit-runtime.sh.
{
  lib,
  replaceVarsWith,
  runtimeShell,
  bash,
  coreutils,
  util-linux,
  gnugrep,
  gnused,
  gawk,
  jq,
  getent,
  s6,
  execline,
  dinit,
  eudev,
  dbus,
  nixithos,

  # Where per-service logs go, and the s6-log directives used for them
  # (the log directory is appended).
  logDir ? "/var/log/s6",
  logScript ? "n10 s1000000 T",
  notificationFd ? 20,
  defaultPath ? "/run/wrappers/bin:/run/current-system/sw/bin:/run/current-system/sw/sbin",
  # Needed only for Type=dbus readiness; services still start without it.
  withDbus ? true,
  verifiedRestart ? false,
}:

replaceVarsWith {
  name = "unit-runtime";
  src = ./unit-runtime.sh;
  dir = "bin";
  isExecutable = true;

  replacements = {
    restartPolicy = if verifiedRestart then nixithos.verified.restartTable else "";
    bash = "${bash}/bin/bash";
    env = "${coreutils}/bin/env";
    mkdir = "${coreutils}/bin/mkdir";
    # Resolve the fixed runtime tools once. The service's own PATH may
    # differ and is applied only after constructing the exec chain.
    unitToolsBin = "${lib.getBin nixithos.unitTools}/bin";
    utilLinuxBin = "${lib.getBin util-linux}/bin";
    coreutilsBin = "${lib.getBin coreutils}/bin";
    s6Bin = "${lib.getBin s6}/bin";
    execlineBin = "${lib.getBin execline}/bin";
    vtWait = "${nixithos.unitTools}/bin/unit-vt-wait";
    bashLoadables = "${bash}/lib/bash";
    path = lib.makeBinPath (
      [
        coreutils
        util-linux
        gnugrep
        gnused
        gawk
        getent
        s6
        execline
        dinit
        nixithos.unitTools
        nixithos.finitCtl
        nixithos.openrcCtl
        eudev
        # (Finit's state of an atom without unit-supervise: initctl -j)
        jq
      ]
      ++ lib.optional withDbus dbus
    )
    + ":${nixithos.finit}/sbin";
    sandbox = "${nixithos.unitSandbox}/bin/unit-sandbox";
    inherit
      logDir
      logScript
      notificationFd
      defaultPath
      ;
  };

  postInstall = ''
    ${bash}/bin/bash -n $target
  '';

  passthru = {
    inherit logDir notificationFd;
  };

  meta = {
    description = "Runs systemd-style units as s6 services";
    mainProgram = "unit-runtime";
    platforms = lib.platforms.linux;
  };
}
