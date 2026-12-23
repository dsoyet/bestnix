{
  lib,
  buildPythonPackage,
  fetchFromGitHub,
  hatchling,
  pytestCheckHook,
  writableTmpDirAsHomeHook,
  vnpy,
  ibapi,
  protobuf-5-29-5,
  tzlocal,
}:

buildPythonPackage {
  pname = "vnpy-ib";
  version = "10.45.1.1.post1";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "dsoyet";
    repo = "vnpy_ib";
    rev = "be31c81f36ca556374514cd89eb1a047a77aed53";
    hash = "sha256-vayhI2k3OldU+a9irzgK7InX0DzuRWP1WSaOroPytG8=";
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

  nativeCheckInputs = [ pytestCheckHook ];
  pythonImportsCheck = [ "vnpy_ib" "vnpy_ib.session" ];

  meta = {
    description = "Interactive Brokers gateway for VeighNa";
    homepage = "https://github.com/dsoyet/vnpy_ib";
    license = lib.licenses.mit;
  };
}
