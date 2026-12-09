# 記録先は podman が渡す -log-file とは別にする。gvproxy はそのファイルを起動のたびに
# 作り直す。記録先は go test が書かないよう、gvproxy の build の ldflags にだけ埋め込む。
{ gvproxy, logPath }:

gvproxy.overrideAttrs (old: {
  pname = "gvproxy-egress-log";

  patches = (old.patches or [ ]) ++ [ ./seams.patch ];

  postPatch = (old.postPatch or "") + ''
    cp -r ${./egresslog} pkg/services/egresslog
    chmod -R u+w pkg/services/egresslog
    substituteInPlace Makefile --replace-fail \
      'LDFLAGS = -s -w $(VERSION_LDFLAGS)' \
      'LDFLAGS = -s -w $(VERSION_LDFLAGS) -X github.com/containers/gvisor-tap-vsock/pkg/services/egresslog.path=${logPath}'
  '';

  # nixpkgs の gvproxy は buildPhase を make に置き換えており、既定の checkPhase は
  # package を 1 つも拾わない。
  checkPhase = ''
    runHook preCheck
    go test ./pkg/services/egresslog
    runHook postCheck
  '';
})
