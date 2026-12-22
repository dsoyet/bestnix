{
  lib,
  fetchFromGitHub,
  python313Packages,
  writableTmpDirAsHomeHook,
  withIB ? false,
  withBinance ? false,
}:

let
  py = python313Packages;
in
py.buildPythonApplication {
  pname = "bridge";
  version = "0.1.0";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "dsoyet";
    repo = "bridge";
    rev = "4899dae5da3e1ea3ca0fac102a6763ff937d603c";
    hash = "sha256-wZPksk2hnq/H3THW+zK96RA2X39QyD72b2YjjDpXmpE=";
  };

  build-system = [ py.hatchling ];
  nativeBuildInputs = [ writableTmpDirAsHomeHook ];

  dependencies = with py; [
    vnpy
    vnpy-rpcservice
    filelock
    tzlocal
    pyzmq
  ] ++ lib.optionals withIB [ vnpy-ib ibapi ]
    ++ lib.optionals withBinance [ vnpy-binance httpx ];

  nativeCheckInputs = [ py.pytestCheckHook ];
  pytestFlags = [ "-rs" ];
  pythonImportsCheck = [
    "bridge"
    "bridge.cli"
    "bridge.rpc"
    "bridge.service"
  ] ++ lib.optionals withIB [ "vnpy_ib" "ibapi" ]
    ++ lib.optionals withBinance [
      "bridge.binance_portfolio"
      "vnpy_binance"
      "vnpy_rest"
      "vnpy_websocket"
    ];

  meta = {
    description = "Headless trading gateway and Python RPC client for VeighNa";
    homepage = "https://github.com/dsoyet/bridge";
    mainProgram = "bridge";
  };
}
