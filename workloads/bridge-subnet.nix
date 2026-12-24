ipv4:
let
  parts = builtins.match "([0-9]{1,3})\\.([0-9]{1,3})\\.([0-9]{1,3})\\.([0-9]{1,3})/([0-9]{1,2})" ipv4;
  toInt = s: builtins.fromJSON (builtins.head (builtins.match "0*([0-9]+)" s));
  octets = map toInt (builtins.genList (i: builtins.elemAt parts i) 4);
  prefixLen = toInt (builtins.elemAt parts 4);

  pow2 = n: if n == 0 then 1 else 2 * pow2 (n - 1);
  blockSize = pow2 (32 - prefixLen);
  rem = n: d: n - d * builtins.div n d;
  addrInt = builtins.foldl' (acc: o: acc * 256 + o) 0 octets;
  netInt = builtins.div addrInt blockSize * blockSize;

  a = builtins.div netInt 16777216;
  b = builtins.div (rem netInt 16777216) 65536;
  c = builtins.div (rem netInt 65536) 256;
  d = rem netInt 256;
  netOctets = [
    a
    b
    c
    d
  ];

  cidr = "${builtins.concatStringsSep "." (map toString netOctets)}/${toString prefixLen}";

  prefixOctetCount =
    if prefixLen == 8 then
      1
    else if prefixLen == 16 then
      2
    else if prefixLen == 24 then
      3
    else if prefixLen == 32 then
      4
    else
      throw "bridge-subnet: octet prefix needs an octet-aligned mask (/8, /16, /24, /32), got /${toString prefixLen}; use .cidr instead";
  prefix =
    builtins.concatStringsSep "." (
      builtins.genList (i: toString (builtins.elemAt netOctets i)) prefixOctetCount
    )
    + ".";
in
if parts == null then
  throw "bridge-subnet: expected IPv4 CIDR string a.b.c.d/len, got ${builtins.toJSON ipv4}"
else if builtins.any (o: o > 255) octets || prefixLen > 32 then
  throw "bridge-subnet: IPv4 octet or prefix length out of range in ${ipv4}"
else
  {
    inherit cidr prefix;
  }
