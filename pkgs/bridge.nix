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
    rev = "d660ff9e9f0e1d789bc16d78f0f2308523149bd2";
    hash = "sha256-/XXl4d+67TZSEj2VnSMax139gjbhRQU5Got21VviSB0=";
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
  ] ++ lib.optionals withIB [ "vnpy_ib" "ibapi" ]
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
