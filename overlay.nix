final: prev: {
  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (pyFinal: pyPrev: {
      ta-lib = pyFinal.callPackage ./pkgs/ta-lib.nix {
        ta-lib-c = final.ta-lib;
      };
      vnpy = pyFinal.callPackage ./pkgs/vnpy.nix { };
    })
  ];
}
