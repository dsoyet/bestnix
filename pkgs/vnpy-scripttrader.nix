{
  lib,
  buildPythonPackage,
  fetchPypi,
  hatchling,
  writableTmpDirAsHomeHook,
  vnpy,
  pandas,
}:

buildPythonPackage (finalAttrs: {
  pname = "vnpy-scripttrader";
  version = "1.2.2";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) version;
    pname = "vnpy_scripttrader";
    hash = "sha256-PzWvAvy7UD13aQDyIlFWW1B25d5l5dpwVH/e9opa4G8=";
  };

  build-system = [ hatchling ];

  nativeBuildInputs = [ writableTmpDirAsHomeHook ];

  dependencies = [
    vnpy
    pandas
  ];

  pythonImportsCheck = [ "vnpy_scripttrader" ];

  meta = {
    description = "Script trading engine for VeighNa";
    homepage = "https://github.com/vnpy/vnpy_scripttrader";
    license = lib.licenses.mit;
  };
})
