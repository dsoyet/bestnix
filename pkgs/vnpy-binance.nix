{
  lib,
  buildPythonPackage,
  fetchPypi,
  hatchling,
  writableTmpDirAsHomeHook,
  vnpy,
  vnpy-rest,
  vnpy-websocket,
  numpy,
}:

buildPythonPackage (finalAttrs: {
  pname = "vnpy-binance";
  version = "2026.8.5";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) version;
    pname = "vnpy_binance";
    hash = "sha256-dmVuYf9XXHRb/VK6nAEfatwZeFMJPYnw3DIkBU93pdg=";
  };

  build-system = [ hatchling ];

  nativeBuildInputs = [ writableTmpDirAsHomeHook ];

  dependencies = [
    vnpy
    vnpy-rest
    vnpy-websocket
    numpy
  ];

  pythonImportsCheck = [ "vnpy_binance" ];

  meta = {
    description = "Binance gateways for VeighNa";
    homepage = "https://github.com/vnpy/vnpy_binance";
    license = lib.licenses.mit;
  };
})
