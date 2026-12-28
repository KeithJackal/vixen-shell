import struct, zlib, sys
from pathlib import Path

def read_png_rgb(path):
    data=Path(path).read_bytes()
    assert data[:8]==b'\x89PNG\r\n\x1a\n'
    pos=8; idat=b''; w=h=bit=ctype=inter=0
    while pos < len(data):
        ln=struct.unpack('>I', data[pos:pos+4])[0]; typ=data[pos+4:pos+8]; chunk=data[pos+8:pos+8+ln]; pos+=12+ln
        if typ==b'IHDR':
            w,h,bit,ctype,comp,filt,inter=struct.unpack('>IIBBBBB', chunk)
        elif typ==b'IDAT':
            idat+=chunk
        elif typ==b'IEND':
            break
    assert bit==8 and inter==0 and ctype in (2,6), (bit,ctype,inter)
    bpp=3 if ctype==2 else 4
    raw=zlib.decompress(idat)
    stride=w*bpp
    rows=[]; prev=bytearray(stride); p=0
    for y in range(h):
        f=raw[p]; p+=1
        line=bytearray(raw[p:p+stride]); p+=stride
        if f==1:
            for i in range(bpp,stride): line[i]=(line[i]+line[i-bpp])&255
        elif f==2:
            for i in range(stride): line[i]=(line[i]+prev[i])&255
        elif f==3:
            for i in range(stride):
                a=line[i-bpp] if i>=bpp else 0
                line[i]=(line[i]+((a+prev[i])>>1))&255
        elif f==4:
            for i in range(stride):
                a=line[i-bpp] if i>=bpp else 0
                b=prev[i]; c=prev[i-bpp] if i>=bpp else 0
                pp=a+b-c
                pa=abs(pp-a); pb=abs(pp-b); pc=abs(pp-c)
                pr=a if pa<=pb and pa<=pc else (b if pb<=pc else c)
                line[i]=(line[i]+pr)&255
        elif f!=0:
            raise ValueError(f)
        rows.append(line); prev=line
    return w,h,bpp,rows

def png_to_raw(png_path):
    w,h,bpp,rows=read_png_rgb(png_path)
    assert w==720 and h==1280
    # background fill for extra 16px columns based on mode name
    name=Path(png_path).name
    if 'light' in name: bg=(255,255,255,255)
    else: bg=(0,0,0,255)
    page=bytearray()
    extra=bytes(bg)*16
    for line in rows:
        # RGB rows -> RGBA
        rgba=bytearray(w*4)
        if bpp==3:
            rgba[0::4]=line[0::3]; rgba[1::4]=line[1::3]; rgba[2::4]=line[2::3]; rgba[3::4]=b'\xff'*w
        else:
            rgba[:]=line
        page+=rgba+extra
    assert len(page)==736*1280*4
    return bytes(page)+bytes(page)

if __name__=='__main__':
    Path(sys.argv[2]).write_bytes(png_to_raw(sys.argv[1]))
