final: prev: {
  bestmcp = final.callPackage ./pkgs/bestmcp.nix { };
  bridge = final.callPackage ./pkgs/bridge.nix { };
  ib-gateway = final.callPackage ./pkgs/ib-gateway.nix { };
  ibc = final.callPackage ./pkgs/ibc.nix { };
  ib-gateway-launcher = final.callPackage ./pkgs/ib-gateway-launcher.nix { };

  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (pyFinal: pyPrev: final.lib.optionalAttrs pyPrev.python.isPy313 {
      bridge = pyFinal.toPythonModule final.bridge;
    })
    (pyFinal: pyPrev: {
      ta-lib = pyFinal.callPackage ./pkgs/ta-lib.nix {
        ta-lib-c = final.ta-lib;
      };
      vnpy = pyFinal.callPackage ./pkgs/vnpy.nix { };
      ibapi = pyFinal.callPackage ./pkgs/ibapi.nix { };
      protobuf-5-29-5 = pyFinal.callPackage ./pkgs/protobuf-5-29-5.nix { };
      sgqlc = pyFinal.callPackage ./pkgs/sgqlc.nix { };
      shinny-structlog = pyFinal.callPackage ./pkgs/shinny-structlog.nix { };
      tqsdk = pyFinal.callPackage ./pkgs/tqsdk.nix { };
      tqsdk-ctpse = pyFinal.callPackage ./pkgs/tqsdk-ctpse.nix { };
      tqsdk-sm = pyFinal.callPackage ./pkgs/tqsdk-sm.nix { };
      vnpy-binance = pyFinal.callPackage ./pkgs/vnpy-binance.nix { };
      vnpy-ib = pyFinal.callPackage ./pkgs/vnpy-ib.nix { };
      vnpy-rest = pyFinal.callPackage ./pkgs/vnpy-rest.nix { };
      vnpy-rpcservice = pyFinal.callPackage ./pkgs/vnpy-rpcservice.nix { };
      vnpy-scripttrader = pyFinal.callPackage ./pkgs/vnpy-scripttrader.nix { };
      vnpy-tqsdk = pyFinal.callPackage ./pkgs/vnpy-tqsdk.nix { };
      vnpy-websocket = pyFinal.callPackage ./pkgs/vnpy-websocket.nix { };
    })
  ];
}
