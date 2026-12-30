#!/usr/bin/env python3
"""Mac uygulamasının simgesinden Windows .ico dosyalarını üretir (yalnızca macOS'ta, sips ile).

Kullanım: python3 -I betikler/ikon-uret.py <AppIcon.icns> <hedef klasör>
uygulama.ico: program simgesi. tepsi-*.ico: bildirim alanı simgeleri (sağ altta durum noktası).
"""
import struct, subprocess, sys, tempfile, zlib
from pathlib import Path

BOYUTLAR = [16, 20, 24, 32, 40, 48, 64, 128, 256]
NOKTALAR = {"tepsi-kapali": None, "tepsi-bagli": (0x32, 0xD3, 0x5A), "tepsi-kismi": (0xFF, 0xB2, 0x3F), "tepsi-hata": (0xFF, 0x5A, 0x52)}


def png_oku(veri):
    """8 bit RGBA, taramasız PNG -> (boyut, bytearray)."""
    konum, idat = 8, b""
    while konum < len(veri):
        uzunluk, tur = struct.unpack(">I4s", veri[konum:konum + 8])
        govde = veri[konum + 8:konum + 8 + uzunluk]
        if tur == b"IHDR":
            en, boy, derinlik, renk, _, _, tarama = struct.unpack(">IIBBBBB", govde)
            assert (derinlik, renk, tarama) == (8, 6, 0), "RGBA bekleniyordu"
        elif tur == b"IDAT":
            idat += govde
        konum += 12 + uzunluk
    ham, adim = zlib.decompress(idat), en * 4
    cikti, onceki = bytearray(), bytearray(adim)
    for y in range(boy):
        bas = y * (adim + 1)
        suzgec, satir = ham[bas], bytearray(ham[bas + 1:bas + 1 + adim])
        for i in range(adim):
            a = satir[i - 4] if i >= 4 else 0
            b, c = onceki[i], onceki[i - 4] if i >= 4 else 0
            if suzgec == 1: ek = a
            elif suzgec == 2: ek = b
            elif suzgec == 3: ek = (a + b) // 2
            elif suzgec == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                ek = a if pa <= pb and pa <= pc else b if pb <= pc else c
            else: ek = 0
            satir[i] = (satir[i] + ek) & 255
        cikti += satir
        onceki = satir
    return en, cikti


def nokta_ciz(boyut, piksel, renk):
    """Beyaz halkalı durum noktası; 4x4 örnekle yumuşatılır."""
    piksel = bytearray(piksel)
    r, halka = boyut * 0.24, max(1.0, boyut * 0.06)
    mx = my = boyut - r - halka
    for y in range(boyut):
        for x in range(boyut):
            ic = dis = 0
            for sy in range(4):
                for sx in range(4):
                    u = ((x + (sx + .5) / 4 - mx) ** 2 + (y + (sy + .5) / 4 - my) ** 2) ** .5
                    ic += u <= r
                    dis += u <= r + halka
            if not dis: continue
            i, oran, ic_oran = (y * boyut + x) * 4, dis / 16, ic / dis
            alfa = piksel[i + 3] / 255
            yeni = oran + alfa * (1 - oran)
            for k in range(3):
                ust = renk[k] * ic_oran + 255 * (1 - ic_oran)
                piksel[i + k] = round((ust * oran + piksel[i + k] * alfa * (1 - oran)) / yeni)
            piksel[i + 3] = round(yeni * 255)
    return piksel


def bmp_girdisi(boyut, piksel):
    """ICO içindeki 32 bit BMP: alttan üste BGRA + boş maske."""
    govde = bytearray()
    for y in reversed(range(boyut)):
        for x in range(boyut):
            r, g, b, a = piksel[(y * boyut + x) * 4:(y * boyut + x) * 4 + 4]
            govde += bytes((b, g, r, a))
    maske = bytes(((boyut + 31) // 32 * 4) * boyut)
    return struct.pack("<IiiHHIIiiII", 40, boyut, boyut * 2, 1, 32, 0, len(govde) + len(maske), 0, 0, 0, 0) + bytes(govde) + maske


def ico_yaz(yol, girdiler):
    konum, baslik, govde = 6 + 16 * len(girdiler), struct.pack("<HHH", 0, 1, len(girdiler)), b""
    for boyut, veri in girdiler:
        baslik += struct.pack("<BBBBHHII", boyut % 256, boyut % 256, 0, 0, 1, 32, len(veri), konum + len(govde))
        govde += veri
    yol.write_bytes(baslik + govde)


def main():
    kaynak, hedef = Path(sys.argv[1]), Path(sys.argv[2])
    with tempfile.TemporaryDirectory() as gecici:
        resimler = {}
        for b in BOYUTLAR:
            png = Path(gecici) / f"{b}.png"
            subprocess.run(["sips", "-s", "format", "png", "-z", str(b), str(b), str(kaynak), "--out", str(png)], check=True, capture_output=True)
            resimler[b] = png.read_bytes()
    ico_yaz(hedef / "uygulama.ico", [(b, resimler[b] if b == 256 else bmp_girdisi(b, png_oku(resimler[b])[1])) for b in BOYUTLAR])
    for ad, renk in NOKTALAR.items():
        girdiler = []
        for b in BOYUTLAR[:6]:
            piksel = png_oku(resimler[b])[1]
            girdiler.append((b, bmp_girdisi(b, nokta_ciz(b, piksel, renk) if renk else piksel)))
        ico_yaz(hedef / f"{ad}.ico", girdiler)


main()
