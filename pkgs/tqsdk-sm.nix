{
  lib,
  buildPythonPackage,
  fetchurl,
  autoPatchelfHook,
  stdenv,
}:

buildPythonPackage (finalAttrs: {
  pname = "tqsdk-sm";
  version = "1.0.5";
  format = "wheel";

  # Only the platform wheel contains smf, smi, sms and their shared libraries.
  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/13/3f/8c41736d1c0b7fb46a62989d35fa9a92d6e1d7bdb4b23bdbe366ef0eaef3/tqsdk_sm-1.0.5-py3-none-manylinux1_x86_64.whl";
    hash = "sha256-wh+U2nhzYpcBau84A3fNNj5/C5Qht9yTYUBaDyBdVS8=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = [ stdenv.cc.cc.lib ];

  pythonImportsCheck = [ "tqsdk_sm" ];

  meta = {
    description = "Native trading helpers for Tianqin";
    homepage = "https://pypi.org/project/tqsdk-sm/";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
  };
})
