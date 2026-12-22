{
  fetchFromGitHub,
  python313Packages,
}:

let
  py = python313Packages;
in
py.buildPythonApplication {
  pname = "bestmcp";
  version = "0.1.0";
  pyproject = true;

  src = fetchFromGitHub {
    owner = "dsoyet";
    repo = "bestmcp";
    rev = "34579c531f085d3fd936ad29b5f1228aff90cb46";
    hash = "sha256-K51WIUIcKVTN/MsV5CiXTzun3JHAcfJ46xa96xyHD/4=";
  };

  build-system = [ py.hatchling ];
  dependencies = with py; [
    mcp_1
    httpx
    pydantic
    uvicorn
    vnpy
    tqsdk
    imapclient
    qrcode
  ];

  nativeCheckInputs = [ py.pytestCheckHook ];
  pythonImportsCheck = [
    "bestmcp.server"
    "bestmcp.trading"
    "bestmcp.tianqin"
    "bestmcp.tdx"
    "bestmcp.email"
    "bestmcp.wechat"
    "vnpy.rpc"
    "tqsdk"
  ];

  meta = {
    description = "Personal Streamable HTTP MCP server for financial research and notifications";
    homepage = "https://github.com/dsoyet/bestmcp";
    mainProgram = "bestmcp";
    platforms = [ "x86_64-linux" ];
  };
}
