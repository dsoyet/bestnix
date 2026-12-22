{
  lib,
  buildPythonPackage,
  fetchurl,
  autoPatchelfHook,
  stdenv,
}:

buildPythonPackage (finalAttrs: {
  pname = "tqsdk-ctpse";
  version = "1.2.1";
  format = "wheel";

  src = fetchurl {
    url = "https://files.pythonhosted.org/packages/f4/41/0a7273d3ca28aeaa3f061552a021a6aaea8077272f75dd39a5b86015f659/tqsdk_ctpse-1.2.1-py3-none-manylinux1_x86_64.whl";
    hash = "sha256-jqvlNvDTFCuLa70UbH10Rosmr8KNB3ZPSNoWNpB9tPU=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = [ stdenv.cc.cc.lib ];

  pythonImportsCheck = [ "tqsdk_ctpse" ];

  meta = {
    description = "CTP system information library for Tianqin";
    homepage = "https://pypi.org/project/tqsdk-ctpse/";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
  };
})
