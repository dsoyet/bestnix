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
    rev = "3152ed1bffbcfd5a9ef97970dff7b2446587e05e";
    hash = "sha256-MvrRL4O6pmMitRIXS8ZvkCl0gMeuNxfMEL58d7wMraw=";
  };

  # The pinned filelock 4.2.4 supports Bridge's FileLock and Timeout API.
  postPatch = ''
    substituteInPlace pyproject.toml \
      --replace-fail 'filelock>=3.20,<4' 'filelock>=3.20,<5'
  '';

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
