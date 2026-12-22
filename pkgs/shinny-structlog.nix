{
  lib,
  buildPythonPackage,
  fetchPypi,
  setuptools,
}:

buildPythonPackage (finalAttrs: {
  pname = "shinny-structlog";
  version = "0.0.4";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) pname version;
    hash = "sha256-4w2xUxTOgfFa8CWw9JcV3P3Lky5Tm/vH1GK4thw6/rM=";
  };

  build-system = [ setuptools ];

  pythonImportsCheck = [ "shinny_structlog" ];

  meta = {
    description = "Structured logging for the Tianqin SDK";
    homepage = "https://pypi.org/project/shinny-structlog/";
    license = lib.licenses.asl20;
  };
})
