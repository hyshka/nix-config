{
  subUidRanges = [
    {
      count = 1;
      startUid = 1000;
    }
    {
      startUid = 274;
      count = 1;
    }
    {
      startUid = 275;
      count = 1;
    }
    {
      startUid = 997;
      count = 1;
    }
    {
      startUid = 998;
      count = 1;
    }
    {
      startUid = 61654;
      count = 1;
    }
    {
      startUid = 999;
      count = 1;
    }
  ];

  subGidRanges = [
    {
      count = 1;
      startGid = 100;
    }
    {
      count = 1;
      startGid = 13000;
    }
    {
      count = 1;
      startGid = 999;
    }
  ];

  idmapAllowlists = {
    lab-default = {
      uid = "274,275,997,998,999,61654";
      gid = "13000";
    };
    lab-gpu = {
      uid = "999";
      gid = "13000,999";
    };
  };
}
