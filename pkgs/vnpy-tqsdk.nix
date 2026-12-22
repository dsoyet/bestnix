{
  lib,
  buildPythonPackage,
  fetchPypi,
  hatchling,
  writableTmpDirAsHomeHook,
  vnpy,
  tqsdk,
  pandas,
}:

buildPythonPackage (finalAttrs: {
  pname = "vnpy-tqsdk";
  version = "3.8.6.2";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) version;
    pname = "vnpy_tqsdk";
    hash = "sha256-g9QYK7WtLNMHSNruIQQG+F4zg65g/pccI/F+g0+Yi8A=";
  };

  build-system = [ hatchling ];

  nativeBuildInputs = [ writableTmpDirAsHomeHook ];

  dependencies = [
    vnpy
    tqsdk
    pandas
  ];

  pythonImportsCheck = [ "vnpy_tqsdk" ];

  meta = {
    description = "Tianqin historical data feed for VeighNa";
    homepage = "https://github.com/vnpy/vnpy_tqsdk";
    license = lib.licenses.mit;
  };
})
