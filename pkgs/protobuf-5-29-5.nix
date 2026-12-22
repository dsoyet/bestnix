{
  lib,
  buildPythonPackage,
  fetchPypi,
  setuptools,
}:

buildPythonPackage (finalAttrs: {
  pname = "protobuf";
  version = "5.29.5";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) pname version;
    hash = "sha256-vBRjuv1LCSkhbDX0N6jihzGit/49mLt3pgDvztWhXIQ=";
  };

  build-system = [ setuptools ];

  pythonImportsCheck = [
    "google.protobuf"
    "google.protobuf.descriptor_pb2"
  ];

  meta = {
    description = "Protocol Buffers runtime required by IB API 10.45.1";
    homepage = "https://pypi.org/project/protobuf/";
    license = lib.licenses.bsd3;
  };
})
