{
  lib,
  buildPythonPackage,
  fetchPypi,
  setuptools,
  writableTmpDirAsHomeHook,
  websockets,
  requests,
  numpy,
  pandas,
  scipy,
  simplejson,
  aiohttp,
  certifi,
  pyjwt,
  psutil,
  shinny-structlog,
  sgqlc,
  filelock,
  tqsdk-ctpse,
  tqsdk-sm,
  packaging,
}:

buildPythonPackage (finalAttrs: {
  pname = "tqsdk";
  version = "3.10.6";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) pname version;
    hash = "sha256-dA25FFDwmAe3lZ3+E+qyQWuGhnm5XkVEG+e7B6cPvs8=";
  };

  build-system = [ setuptools ];

  nativeBuildInputs = [ writableTmpDirAsHomeHook ];

  dependencies = [
    websockets
    requests
    numpy
    pandas
    scipy
    simplejson
    aiohttp
    certifi
    pyjwt
    psutil
    shinny-structlog
    sgqlc
    filelock
    tqsdk-ctpse
    tqsdk-sm
    packaging
  ];

  pythonImportsCheck = [ "tqsdk" ];

  meta = {
    description = "Tianqin quantitative trading SDK";
    homepage = "https://pypi.org/project/tqsdk/";
    license = lib.licenses.asl20;
  };
})
