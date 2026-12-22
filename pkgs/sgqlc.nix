{
  lib,
  buildPythonPackage,
  fetchPypi,
  poetry-core,
  graphql-core,
  pytestCheckHook,
  pytest-asyncio,
  httpx,
  respx,
  requests,
  websocket-client,
}:

buildPythonPackage (finalAttrs: {
  pname = "sgqlc";
  version = "19";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) pname version;
    hash = "sha256-nffEglRor1vRqW8TPySJkBxm23lO9GNEs2FEzBFx3zU=";
  };

  build-system = [ poetry-core ];

  dependencies = [ graphql-core ];

  nativeCheckInputs = [
    pytestCheckHook
    pytest-asyncio
    httpx
    respx
    requests
    websocket-client
  ];

  # Run the full sdist suite, including doctests, without CI coverage reporting.
  pytestFlags = [ "-o" "addopts=--import-mode=importlib --doctest-modules" ];

  pythonImportsCheck = [ "sgqlc" ];

  meta = {
    description = "GraphQL client for Python";
    homepage = "https://pypi.org/project/sgqlc/";
    license = lib.licenses.isc;
  };
})
