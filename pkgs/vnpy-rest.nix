{
  lib,
  buildPythonPackage,
  fetchPypi,
  hatchling,
  requests,
}:

buildPythonPackage (finalAttrs: {
  pname = "vnpy-rest";
  version = "1.2.0";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) version;
    pname = "vnpy_rest";
    hash = "sha256-wUefQ4lPH6ZdePKWK/+1JcBnNueYkkBQcua7iW+Eaiw=";
  };

  build-system = [ hatchling ];

  dependencies = [ requests ];

  pythonImportsCheck = [ "vnpy_rest" ];

  meta = {
    description = "REST client for VeighNa";
    homepage = "https://github.com/vnpy/vnpy_rest";
    license = lib.licenses.mit;
  };
})
