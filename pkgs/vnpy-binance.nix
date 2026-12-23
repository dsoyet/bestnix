{
  lib,
  buildPythonPackage,
  fetchFromGitHub,
  hatchling,
  pytestCheckHook,
  writableTmpDirAsHomeHook,
  vnpy,
  vnpy-rest,
  vnpy-websocket,
  numpy,
  httpx,
  websocket-client,
}:

buildPythonPackage {
  pname = "vnpy-binance";
  version = "2026.8.5.post1";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "dsoyet";
    repo = "vnpy_binance";
    rev = "621182d52b094da4fd527e8449194d7d166990ae";
    hash = "sha256-plTmQEv+HvEfNIzcclzu3L5gp/ScYyrV5IMQCaoHwII=";
  };

  build-system = [ hatchling ];

  nativeBuildInputs = [ writableTmpDirAsHomeHook ];

  dependencies = [
    vnpy
    vnpy-rest
    vnpy-websocket
    numpy
    httpx
    websocket-client
  ];

  nativeCheckInputs = [ pytestCheckHook ];
  pythonImportsCheck = [
    "vnpy_binance"
    "vnpy_binance.portfolio_gateway"
    "vnpy_binance.spot_gateway"
    "vnpy_binance.portfolio"
    "vnpy_binance.binance_income"
    "vnpy_binance.wallet"
  ];

  meta = {
    description = "Binance gateways for VeighNa";
    homepage = "https://github.com/dsoyet/vnpy_binance";
    license = lib.licenses.mit;
  };
}
