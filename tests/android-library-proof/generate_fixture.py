"""Create synthetic SAF audio/art fixtures; no user files, network, or copyrighted media."""
import argparse
import math
import pathlib
import struct
import subprocess
import wave
import zlib

parser = argparse.ArgumentParser()
parser.add_argument('--output', type=pathlib.Path, required=True)
parser.add_argument('--ffmpeg', required=True)
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=True)
pcm = b''.join(struct.pack('<h', int(6000 * math.sin(2 * math.pi * 440 * i / 16000))) for i in range(16000))
with wave.open(str(args.output / 'fallback.wav'), 'wb') as output:
    output.setparams((1, 2, 16000, 0, 'NONE', 'not compressed'))
    output.writeframes(pcm)

def chunk(kind, data):
    return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data))

png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 2, 2, 8, 2, 0, 0, 0))
       + chunk(b'IDAT', zlib.compress(b'\x00\x55\xaa\x33\x55\xaa\x33' * 2)) + chunk(b'IEND', b''))
(args.output / 'artwork.png').write_bytes(png)
for name, title in [('tagged.mp3', 'Proof Tagged Title'), ('replacement.mp3', 'Proof Updated Title')]:
    subprocess.run([args.ffmpeg, '-hide_banner', '-loglevel', 'error', '-y', '-i', str(args.output / 'fallback.wav'),
                    '-i', str(args.output / 'artwork.png'), '-map', '0:a', '-map', '1:v', '-c:a', 'libmp3lame',
                    '-c:v', 'copy', '-id3v2_version', '3', '-metadata', f'title={title}',
                    '-metadata', 'artist=Proof Artist', '-metadata', 'album=Proof Album', '-metadata', 'genre=Proof Genre',
                    '-metadata', 'date=2024', '-disposition:v', 'attached_pic', str(args.output / name)], check=True)
