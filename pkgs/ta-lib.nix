{
  lib,
  buildPythonPackage,
  fetchPypi,
  setuptools,
  wheel,
  cython,
  numpy,
  build,
  ta-lib-c,
}:

buildPythonPackage (finalAttrs: {
  pname = "ta-lib";
  version = "0.7.1";
  pyproject = true;

  src = fetchPypi {
    pname = "ta_lib";
    inherit (finalAttrs) version;
    hash = "sha256-0o7CgtWClMbtPGBMOxHMO1hDzt2EvzgxxRLKQTnQyvQ=";
  };

  build-system = [
    setuptools
    wheel
    cython
    numpy
  ];

  dependencies = [
    build
    numpy
  ];

  # Reuse the native TA-Lib already packaged in Nixpkgs.
  buildInputs = [ ta-lib-c ];
  env = {
    TA_INCLUDE_PATH = "${lib.getDev ta-lib-c}/include";
    TA_LIBRARY_PATH = "${lib.getLib ta-lib-c}/lib";
  };

  pythonImportsCheck = [ "talib" "talib.abstract" "talib.stream" ];

  meta = {
    description = "Python wrapper for TA-Lib";
    homepage = "https://github.com/TA-Lib/ta-lib-python";
    changelog = "https://github.com/TA-Lib/ta-lib-python/blob/v${finalAttrs.version}/CHANGELOG";
    license = lib.licenses.bsd2;
    platforms = ta-lib-c.meta.platforms;
  };
})
