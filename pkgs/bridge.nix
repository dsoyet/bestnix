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
    rev = "ad59ca753e8c793e28634f5bdfdf233f675f0fed";
    hash = "sha256-3wOuoundILmeGpa2zN2VWNDVZacG9AXQXRKkYXrRDi4=";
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
      "vnpy_binance.portfolio_gateway"
      "vnpy_binance.spot_gateway"
      "bridge.portfolio"
      "vnpy_rest"
      "vnpy_websocket"
    ];

  meta = {
    description = "Headless trading gateway and Python RPC client for VeighNa";
    homepage = "https://github.com/dsoyet/bridge";
    mainProgram = "bridge";
  };
}
