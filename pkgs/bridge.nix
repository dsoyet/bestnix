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
  version = "0.2.0";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "dsoyet";
    repo = "bridge";
    rev = "01018de85f69defb4c74914cb9ba5a4fb880eb09";
    hash = "sha256-KwpW6M51kaOpPyRjeyNqP1HhLEKr3Qj7Iwhabco7B1o=";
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
    ++ lib.optionals withBinance [ vnpy-binance ];

  nativeCheckInputs = [ py.pytestCheckHook ];
  pytestFlags = [ "-rs" ];
  pythonImportsCheck = [
    "bridge"
    "bridge.cli"
    "bridge.rpc"
    "bridge.service"
  ] ++ lib.optionals withIB [ "vnpy_ib" "vnpy_ib.session" "ibapi" ]
    ++ lib.optionals withBinance [
      "vnpy_binance.portfolio_gateway"
      "vnpy_binance.spot_gateway"
      "vnpy_binance.portfolio"
      "vnpy_binance.binance_income"
      "vnpy_binance.wallet"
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
