#!/usr/bin/env python3
"""Builds MVC (Blu-ray 3D) test files.

  make_mvc_fixture.py merge left.264 right.264 output.264
      Merges two x264 streams encoded with the same frame structure into one
      Stereo High stream. The right eye must be encoded with SPS/PPS ID 1.
  make_mvc_fixture.py mkv stream.264 order.txt fps output.mkv [audio.ac3]
  make_mvc_fixture.py ssif stream.264 order.txt fps output.ssif
      order.txt is the output of `mvc_tool order`; it sets the display times.
"""
import struct
import sys


def split_nals(data):
    nals, start = [], data.find(b'\0\0\1')
    while start >= 0:
        nxt = data.find(b'\0\0\1', start + 3)
        end = len(data) if nxt < 0 else nxt
        nals.append(data[start + 3:end].rstrip(b'\0'))
        start = nxt
    return nals


def unescape(nal):
    out, zeros = bytearray(), 0
    for b in nal:
        if zeros == 2 and b == 3:
            zeros = 0
            continue
        zeros = zeros + 1 if b == 0 else 0
        out.append(b)
    return bytes(out)


def escape(rbsp):
    out, zeros = bytearray(), 0
    for b in rbsp:
        if zeros == 2 and b <= 3:
            out.append(3)
            zeros = 0
        zeros = zeros + 1 if b == 0 else 0
        out.append(b)
    return bytes(out)


def ue(v):
    s = bin(v + 1)[2:]
    return '0' * (len(s) - 1) + s


def to_subset_sps(sps):
    rbsp = bytearray(unescape(sps))
    level = rbsp[3]
    rbsp[1] = 128  # Stereo High
    bits = ''.join(f'{b:08b}' for b in rbsp[1:]).rstrip('0')[:-1]
    bits += '1'                              # bit_equal_to_one
    bits += ue(1) + ue(0) + ue(1)            # two views: 0 and 1
    bits += ue(0) * 4                        # no inter-view references
    bits += ue(0) + f'{level:08b}'
    bits += ue(0) + '000' + ue(1) + ue(0) + ue(1) + ue(1)
    bits += '0' + '0' + '1'                  # no VUI, no extension, end
    bits += '0' * (-len(bits) % 8)
    body = bytes(int(bits[i:i + 8], 2) for i in range(0, len(bits), 8))
    return bytes([0x60 | 15]) + escape(body)


def access_units(nals):
    units, current, has_slice = [], [], False
    for nal in nals:
        kind = nal[0] & 31
        first = kind in (1, 5) and nal[1] & 0x80
        if has_slice and (first or kind in (6, 7, 8, 9, 14)):
            units.append(current)
            current, has_slice = [], False
        current.append(nal)
        has_slice |= kind in (1, 5)
    units.append(current)
    return units


def merge(left, right, out):
    lefts = access_units(split_nals(open(left, 'rb').read()))
    rights = access_units(split_nals(open(right, 'rb').read()))
    with open(out, 'wb') as f:
        for a, b in zip(lefts, rights):
            nals = [n for n in a if n[0] & 31 != 6]
            for nal in b:
                kind = nal[0] & 31
                if kind == 7:
                    nals.append(to_subset_sps(nal))
                elif kind == 8:
                    nals.append(nal)
                elif kind in (1, 5):
                    idr = kind == 5
                    ext = (0 << 23) | ((not idr) << 22) | (1 << 6) | (idr << 2) | 1
                    nals.append(bytes([nal[0] & 0x60 | 20]) + struct.pack('>I', ext)[1:] + nal[1:])
            for nal in nals:
                f.write(b'\0\0\0\1' + nal)


def timed_units(stream, order):
    units = access_units(split_nals(open(stream, 'rb').read()))
    shown = [int(line) for line in open(order)]
    display = {unit: i for i, unit in enumerate(shown)}
    return [(display[i], u) for i, u in enumerate(units) if i in display]


def vint(n):
    return struct.pack('>Q', n | 1 << 56)


def element(ident, data):
    return bytes.fromhex(ident) + vint(len(data)) + data


def uint(ident, value):
    return element(ident, value.to_bytes(8, 'big'))


def ac3_frames(path):
    data = open(path, 'rb').read()
    size = data.find(b'\x0b\x77', 2)
    return [data[i:i + size] for i in range(0, len(data) - size + 1, size)]


def mkv(stream, order, fps, out, audio=None):
    units = timed_units(stream, order)
    sps = next(n for _, u in units for n in u if n[0] & 31 == 7)
    pps = next(n for _, u in units for n in u if n[0] & 31 == 8)
    avcc = bytes([1, sps[1], sps[2], sps[3], 0xFF, 0xE1]) + struct.pack('>H', len(sps)) + sps
    avcc += b'\1' + struct.pack('>H', len(pps)) + pps
    video = uint('B0', 1920) + uint('BA', 1080) + uint('53B8', 13)
    tracks = element('AE', uint('D7', 1) + uint('73C5', 1) + uint('83', 1) +
                     uint('23E383', round(1e9 / fps)) + element('86', b'V_MPEG4/ISO/AVC') +
                     element('63A2', avcc) + element('E0', video))
    blocks = [(round(d * 1000 / fps), 1, bool(any(n[0] & 31 == 5 for n in u)),
               b''.join(struct.pack('>I', len(n)) + n for n in u)) for d, u in units]
    decode_ms = [round(i * 1000 / fps) for i in range(len(blocks))]
    timeline = list(zip(decode_ms, blocks))
    if audio:
        tracks += element('AE', uint('D7', 2) + uint('73C5', 2) + uint('83', 2) +
                          element('86', b'A_AC3') +
                          element('E1', element('B5', struct.pack('>d', 48000)) + uint('9F', 2)))
        timeline += [(i * 32, (i * 32, 2, True, f)) for i, f in enumerate(ac3_frames(audio))]
        timeline.sort(key=lambda e: e[0])
    info = uint('2AD7B1', 1000000) + element('4489', struct.pack('>d', len(blocks) * 1000 / fps))
    clusters, cues, base, body = [], [], None, b''
    for _, (ms, track, key, data) in timeline:
        if base is None or (track == 1 and key):
            if body:
                clusters.append((base, body))
            base, body = ms, b''
        body += element('A3', bytes([0x80 | track]) + struct.pack('>h', ms - base) +
                        (b'\x80' if key else b'\0') + data)
    clusters.append((base, body))
    head = element('1549A966', info) + element('1654AE6B', element('EC', b'') + tracks)
    position, packed = len(head), b''
    for base, body in clusters:
        cues.append(element('BB', uint('B3', base) + element('B7', uint('F7', 1) + uint('F1', position))))
        cluster = element('1F43B675', uint('E7', base) + body)
        packed += cluster
        position += len(cluster)
    segment = head + packed + element('1C53BB6B', b''.join(cues))
    seek = element('114D9B74', element('4DBB', element('53AB', bytes.fromhex('1C53BB6B')) + uint('53AC', 0)))
    shift = len(seek)
    cues = [element('BB', uint('B3', b) + element('B7', uint('F7', 1) + uint('F1', p + shift)))
            for (b, _), p in zip(clusters, _positions(head, clusters))]
    seek = element('114D9B74', element('4DBB', element('53AB', bytes.fromhex('1C53BB6B')) +
                                       uint('53AC', shift + len(head) + len(packed))))
    segment = seek + head + packed + element('1C53BB6B', b''.join(cues))
    ebml = element('1A45DFA3', element('4282', b'matroska') + uint('4287', 4) + uint('4285', 2))
    open(out, 'wb').write(ebml + element('18538067', segment))


def _positions(head, clusters):
    position, result = len(head), []
    for base, body in clusters:
        result.append(position)
        position += len(element('1F43B675', uint('E7', base) + body))
    return result


def crc32_mpeg(data):
    crc = 0xFFFFFFFF
    for b in data:
        crc ^= b << 24
        for _ in range(8):
            crc = (crc << 1 ^ 0x04C11DB7 if crc & 0x80000000 else crc << 1) & 0xFFFFFFFF
    return struct.pack('>I', crc)


class M2ts:
    def __init__(self):
        self.counters = {}

    def packets(self, pid, payload, section=False):
        out, first = [], True
        if section:
            payload = b'\0' + payload
        while payload:
            chunk, payload = payload[:184], payload[184:]
            counter = self.counters.get(pid, 0)
            self.counters[pid] = counter + 1 & 15
            head = bytes([0x47, (0x40 if first else 0) | pid >> 8, pid & 255])
            pad = 184 - len(chunk)
            if section:
                body = bytes([0x10 | counter]) + chunk + b'\xff' * pad
            elif pad:
                field = b'' if pad == 1 else b'\0' + b'\xff' * (pad - 2)
                body = bytes([0x30 | counter, pad - 1]) + field + chunk
            else:
                body = bytes([0x10 | counter]) + chunk
            out.append(b'\0\0\0\0' + head + body)
            first = False
        return b''.join(out)

    def tables(self, pid, kind):
        def section(table, ident, content):
            body = struct.pack('>H', ident) + b'\xc1\0\0' + content
            data = bytes([table]) + struct.pack('>H', 0xB000 | len(body) + 4) + body
            return data + crc32_mpeg(data)
        pat = section(0, 1, struct.pack('>HH', 1, 0xE100))
        pmt = section(2, 1, struct.pack('>HH', 0xE000 | pid, 0xF000) +
                      bytes([kind]) + struct.pack('>HH', 0xE000 | pid, 0xF000))
        return self.packets(0, pat, True) + self.packets(0x100, pmt, True)

    def pes(self, pid, pts, data):
        stamp = bytes([0x21 | pts >> 29 & 14, pts >> 22 & 255, pts >> 14 & 254 | 1,
                       pts >> 7 & 255, pts << 1 & 254 | 1])
        return self.packets(pid, b'\0\0\1\xe0\0\0\x80\x80\x05' + stamp + data)


def ssif(stream, order, fps, out, extent=24):
    units = timed_units(stream, order)
    base_ts, dep_ts = M2ts(), M2ts()
    start = 54000000  # Blu-ray time starts at 600 seconds
    with open(out, 'wb') as f:
        for i in range(0, len(units), extent):
            group = units[i:i + extent]
            for ts, pid, kind, wanted in ((dep_ts, 0x1012, 0x20, (15, 20)),
                                          (base_ts, 0x1011, 0x1B, None)):
                f.write(ts.tables(pid, kind))
                for shown, unit in group:
                    pts = start + round(shown * 90000 / fps)
                    dependent, seen = [], False
                    base = []
                    for nal in unit:
                        t = nal[0] & 31
                        seen |= t in (15, 20)
                        (dependent if seen else base).append(nal)
                    chosen = dependent if wanted else base
                    if chosen:
                        f.write(ts.pes(pid, pts, b''.join(b'\0\0\0\1' + n for n in chosen)))


if __name__ == '__main__':
    command, *args = sys.argv[1:]
    if command == 'merge':
        merge(*args)
    elif command == 'mkv':
        mkv(args[0], args[1], eval(args[2]), *args[3:])
    elif command == 'ssif':
        ssif(args[0], args[1], eval(args[2]), args[3])
