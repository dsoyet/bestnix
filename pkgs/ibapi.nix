{
  lib,
  buildPythonPackage,
  fetchurl,
  protobuf-5-29-5,
}:

buildPythonPackage (finalAttrs: {
  pname = "ibapi";
  version = "10.45.1";
  format = "wheel";

  # vn.py distributes the TWS API version required by vnpy-ib outside PyPI.
  src = fetchurl {
    url = "https://simulation.vnpy.com/packages/ibapi-${finalAttrs.version}-py3-none-any.whl";
    hash = "sha256-xwUIEpS4CkVfDogaA+JD5GUyQ87fkfQdxVKWp2g3qY8=";
  };

  dependencies = [ protobuf-5-29-5 ];

  pythonImportsCheck = [
    "ibapi.client"
    "ibapi.wrapper"
  ];

  meta = {
    description = "Interactive Brokers Python API";
    homepage = "https://interactivebrokers.github.io/";
    license = lib.licenses.unfree;
  };
})
