{
  lib,
  buildPythonPackage,
  fetchPypi,
  hatchling,
  writableTmpDirAsHomeHook,
  vnpy,
}:

buildPythonPackage (finalAttrs: {
  pname = "vnpy-rpcservice";
  version = "1.1.0";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) version;
    pname = "vnpy_rpcservice";
    hash = "sha256-iIA4rXHTeZKbJsXwp8vI0Ya7Ui/6Cw4O28qmpX2qq64=";
  };

  build-system = [ hatchling ];

  nativeBuildInputs = [ writableTmpDirAsHomeHook ];

  dependencies = [ vnpy ];

  pythonImportsCheck = [ "vnpy_rpcservice" ];

  meta = {
    description = "RPC service for VeighNa";
    homepage = "https://github.com/vnpy/vnpy_rpcservice";
    license = lib.licenses.mit;
  };
})
