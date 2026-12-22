{
  lib,
  buildPythonPackage,
  fetchPypi,
  hatchling,
  writableTmpDirAsHomeHook,
  vnpy,
  ibapi,
  protobuf-5-29-5,
  tzlocal,
}:

buildPythonPackage (finalAttrs: {
  pname = "vnpy-ib";
  version = "10.45.1.0";
  pyproject = true;

  src = fetchPypi {
    inherit (finalAttrs) version;
    pname = "vnpy_ib";
    hash = "sha256-8d9aEu0zD15I4yz1DtFLnMiTtsgshGXyazLtPZ202qI=";
  };

  build-system = [ hatchling ];

  nativeBuildInputs = [ writableTmpDirAsHomeHook ];

  # Minimal containers may have no timezone name. Let tzlocal resolve the
  # zone directly, including its localtime-file and UTC fallbacks.
  postPatch = ''
    substituteInPlace vnpy_ib/ib_gateway.py \
      --replace-fail 'from tzlocal import get_localzone_name' 'from tzlocal import get_localzone' \
      --replace-fail 'ZoneInfo(get_localzone_name())' 'get_localzone()'
  '';

  dependencies = [
    vnpy
    ibapi
    protobuf-5-29-5
    tzlocal
  ];

  pythonImportsCheck = [ "vnpy_ib" ];

  meta = {
    description = "Interactive Brokers gateway for VeighNa";
    homepage = "https://github.com/vnpy/vnpy_ib";
    license = lib.licenses.mit;
  };
})
