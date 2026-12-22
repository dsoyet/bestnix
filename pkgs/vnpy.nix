{
  lib,
  buildPythonPackage,
  fetchPypi,
  pythonOlder,
  writableTmpDirAsHomeHook,
  hatchling,
  babel,
  tzlocal,
  numpy,
  pandas,
  ta-lib,
  deap,
  pyzmq,
  plotly,
  tqdm,
  loguru,
  nbformat,
  requests,
  pyside6,
  pyqtgraph,
  qdarkstyle,
  qrcode,
  polars,
  scipy,
  scikit-learn,
  lightgbm,
  torch,
  pyarrow,
  pandas-stubs,
  scipy-stubs,
}:

buildPythonPackage (finalAttrs: {
  pname = "vnpy";
  version = "4.6.0";
  pyproject = true;
  disabled = pythonOlder "3.13";

  src = fetchPypi {
    inherit (finalAttrs) pname version;
    hash = "sha256-X9JK/Am8ZzVJCOK329wlB9g307ORcEz1IMSpZNC35I4=";
  };

  # Babel is needed by the upstream Hatch locale compilation hook.
  build-system = [
    hatchling
    babel
  ];

  nativeBuildInputs = [ writableTmpDirAsHomeHook ];

  dependencies = [
    tzlocal
    numpy
    pandas
    ta-lib
    deap
    pyzmq
    plotly
    tqdm
    loguru
    nbformat
    requests
  ];

  # These extras remain optional; headless servers do not pull Qt or Torch.
  optional-dependencies = {
    gui = [
      pyside6
      pyqtgraph
      qdarkstyle
      qrcode
    ] ++ qrcode.optional-dependencies.pil;
    alpha = [
      polars
      scipy
      scikit-learn
      lightgbm
      torch
      pyarrow
    ];
    dev = [
      pandas-stubs
      scipy-stubs
      hatchling
      babel
    ];
  };

  pythonImportsCheck = [
    "vnpy"
    "vnpy.event"
    "vnpy.rpc"
    "vnpy.trader.engine"
    "vnpy.trader.utility"
  ];

  meta = {
    description = "Framework for developing quantitative trading systems";
    homepage = "https://www.vnpy.com";
    changelog = "https://github.com/vnpy/vnpy/blob/${finalAttrs.version}/CHANGELOG.md";
    license = lib.licenses.mit;
  };
})
