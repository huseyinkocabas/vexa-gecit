#!/usr/bin/env python3
"""Üretilen .exe'nin yapısını denetler: 64 bit, pencereli program, simge ve manifest içeriyor, kişisel yol sızdırmıyor."""
import getpass, struct, sys

veri = open(sys.argv[1], "rb").read()
pe = struct.unpack_from("<I", veri, 0x3C)[0]
assert veri[:2] == b"MZ" and veri[pe:pe + 4] == b"PE\0\0", "geçerli bir Windows programı değil"
makine, bolum_sayisi = struct.unpack_from("<HH", veri, pe + 4)
ek = pe + 24
assert makine == 0x8664, "64 bit (x64) değil"
assert struct.unpack_from("<H", veri, ek)[0] == 0x20B, "PE32+ değil"
assert struct.unpack_from("<H", veri, ek + 68)[0] == 2, "pencereli program değil (konsol açılır)"
kaynak_rva = struct.unpack_from("<I", veri, ek + 112 + 2 * 8)[0]
bolumler = ek + struct.unpack_from("<H", veri, pe + 20)[0]
for i in range(bolum_sayisi):
    boy, rva, ham, konum = struct.unpack_from("<IIII", veri, bolumler + i * 40 + 8)
    if rva <= kaynak_rva < rva + max(boy, ham): kok = konum + kaynak_rva - rva
adet = sum(struct.unpack_from("<HH", veri, kok + 12))
turler = {struct.unpack_from("<I", veri, kok + 16 + i * 8)[0] for i in range(adet)}
assert {3, 14} <= turler, "program simgesi yok"
assert 24 in turler and b"PerMonitorV2" in veri and b'level="asInvoker"' in veri, "manifest yok"
ad = getpass.getuser()
for kod in ("utf-8", "utf-16-le"):
    assert ad.encode(kod) not in veri, f"kullanıcı adı dosyada geçiyor ({kod})"
print(f"paket denetimi: geçti ({len(veri) / 1e6:.0f} MB)")
