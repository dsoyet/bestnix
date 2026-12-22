{
  lib,
  buildPythonPackage,
  fetchPypi,
  hatchling,
  websocket-client,
}:

buildPythonPackage (finalAttrs: {
  pname = "vnpy-websocket";
  version = "1.1.1";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) version;
    pname = "vnpy_websocket";
    hash = "sha256-x59GvN/Sutj5l86yvd9aIGWGQbmnMrPRApUD7dp2zbk=";
  };

  build-system = [ hatchling ];

  dependencies = [ websocket-client ];

  pythonImportsCheck = [ "vnpy_websocket" ];

  meta = {
    description = "WebSocket client for VeighNa";
    homepage = "https://github.com/vnpy/vnpy_websocket";
    license = lib.licenses.mit;
  };
})
