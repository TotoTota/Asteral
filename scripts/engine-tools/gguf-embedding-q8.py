#!/usr/bin/env python3
"""Writes a copy of a GGUF whose BF16 token embedding is Q8_0; every other tensor is copied byte for byte.

    gguf-embedding-q8.py [--m4 <bytes>] <in.gguf> <out.gguf>

Splash keeps the token embedding in GPU memory. In DASLab's GSQ-RCO quants it is BF16 (2.69 GB for Muse Glimmer 1.5),
which alone pushes the model over the GPU budget of a 24 GB Mac; Q8_0 takes 1.43 GB. The rows are quantized as
llama.cpp's quantize_row_q8_0_ref does (blocks of 32: an f16 scale and 32 int8 codes). Needs only numpy (Splash's own
Python has it). The output is written beside its final name and renamed when complete.

--m4 is for M3 and M4 GPUs. Splash checks eight drafted tokens at a time, and on those GPUs its kernels take 20-50%
longer to do that in the 2- and 3-bit formats than in Q4_K. So this mode also re-stores tensors as Q4_K, those that gain
the most first, up to <bytes> of tensors. These are the same trained weights in finer steps, not a new quantization of
the model: the fit below adds 1-2% error to IQ3 tensors and 4-5% to the others. The grids are from llama.cpp's gguf-py
(MIT).
"""
import os
import struct
import sys
from concurrent.futures import ThreadPoolExecutor

import numpy as np

BF16, Q8_0, Q2_K, Q3_K, Q4_K, IQ3_XXS, IQ3_S, IQ2_S = 30, 8, 10, 11, 12, 18, 21, 22
# Bytes of a block of 256 weights.
BLOCK = {Q2_K: 84, Q3_K: 110, Q4_K: 144, IQ3_XXS: 98, IQ3_S: 110, IQ2_S: 82}
SCALAR = {0: 1, 1: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 7: 1, 10: 8, 11: 8, 12: 8}


def q8_0(raw):
    """BF16 bytes (a multiple of 32 values) as Q8_0 blocks."""
    x = (np.frombuffer(raw, "<u2").astype("<u4") << 16).view("<f4").reshape(-1, 32)
    d = np.abs(x).max(axis=1, keepdims=True) / np.float32(127)
    inv = np.divide(np.float32(1), d, out=np.zeros_like(d), where=d != 0)
    v = x * inv
    q = np.trunc(v + np.copysign(np.float32(0.5), v)).astype(np.int8)
    out = np.empty((len(x), 34), np.uint8)
    out[:, :2] = d.astype("<f2").view(np.uint8).reshape(-1, 2)
    out[:, 2:] = q.view(np.uint8)
    return out.tobytes()


GRID_IQ2_S = (
    "00000200050008000a0011001400160019002000220025002800410044004600490050005200550058006100640066006900800082008500"
    "880091009400a000a500aa000101040106010901100112011501180121012401400142014501480151015401560159016001650168018101"
    "8401900192019501a101a40100020202050208021102140220022a02410244024602490250025502800285028a029402a202010404040604"
    "09041004120415041804210424042604290440044204450448044a0451045404560459046004620465048104840486048904900495049804"
    "a104a40400050205050508050a05110514051605190520052505280541054405460549055005520555055805610564058005820585058805"
    "91059405a0050106040606060906100615064006450648065106540660068106840690060008020805080808110814081608190820082508"
    "2a084108440846084908500852085508580861086408800885089408aa080109040910091209150918092109400945094809510954096009"
    "81099009000a110a140a220a280a2a0a500a990a011004100610091010101210151018102110241026104010421045104810511054105610"
    "59106010621065106810811084108610901095109810a110a41000110211051108110a111111141116111911201122112511281141114411"
    "4611491150115211551158116111641180118211851188119111941101120412091210121512211224124012451251125412811284129012"
    "001402140514081411141414161419142014251428144114441446144914501452145514581461146414801482148514881491149414a014"
    "0115041506150915101512151515181521152415401542154515481551155415601581158415901500160516081611161416201641164416"
    "50168016aa160118041806180918101815181818211840184218451848185118541860188118841800190219051908191119141920194119"
    "441950196919a219041a101a401a561a00200220052008201120142016201920202025202a2041204420502052205520642080208a209420"
    "aa2001210421102112211521212140214221452151215421602181218421902100220a22222228222a224422502288228a22a82201240424"
    "0624092410241524182421242424402442244524482451245424602481248424902400250525082511251425202541254425502566258025"
    "0126042610264026592600280528112814284128442850288a28aa2801290429102995290a2a222a642a882a8a2a01400440064009401040"
    "1240154018401a4021402440264040404240454048404a40514054405640594060406240654081408440904095409840a140a44000410241"
    "0541084111411441164119412041224125414141444146414941504152415541584161416441804182418541884191419441a04101420442"
    "104212421542184224424042454248425142544260428142844200440244054408440a441144144416441944204422442544284441444444"
    "46444944504452445544584461446444804482448544884491449444a0440145044506450945104512451545184521452445404542454545"
    "48455145544560456a4581458445904500460246054608461146144620464146444650468046a54601480448094810481248154818482148"
    "2448404842484548484851485448604884489048004902490549084911491449204941494449504980499649014a044a104a404a00500250"
    "0550085011501450165019502050225025502850415044504650495050505250555058506150645080508250855088509150945001510451"
    "0651095110511251155118512151245140514251455148515151545160518151845190510052055208521152145220524152445250526952"
    "8052015404540654095410541254155418542154245440544254455448545154545460548154845490540055025505550855115514552055"
    "41554455505580550156045610562656405600580258055808581158145820584158445850585a5880580159045910594059005a195a855a"
    "a85a016004600660106012601560186021602460406045604860516054606060846090600061026105610861116114612061416144615061"
    "806199610462106240625662a162006405640864116414642064416444645064806401650465106540654a65686592650066946601680468"
    "10686568986800692a69426aa16a008002800580088011801480198020802580418044805080528055805880618080808580918094800181"
    "04810981108112811581188121812481408142814581488151815481818184819081a981008205820a821182148241824482508201840484"
    "0684098410841284158418842184408442844584488451845484608481848484908400850285058508851185148520854185448550858085"
    "8a85018604861086298640860088058811881488418844885088a2880189048940896589228a588a5a8a828aa28a01900490099010901290"
    "159018902490409042904590489051905490609081908490909000910591119114914191449150915a910192049210924092a69200940294"
    "059408941194149420944194449450948094969401950495109540959895a19500964696649601980498109826984098a998009949995299"
    "909a00a005a00aa014a022a02aa041a044a050a0a2a0aaa040a165a102a20aa222a228a22aa282a288a28aa2a8a201a404a410a440a489a4"
    "a4a400a519a551a60aa828a8a2a854a986a908aa0aaa20aa22aa28aa88aaaaaa"
)
GRID_IQ3_XXS = (
    "0000020004001100130017002000220031004200730075000101030110011201210125013001320141015401700100020202040211022002"
    "2202310233023702510257027502010307031003120325037003130437044404570473047504010507053205520535066406100714071607"
    "4307610701100310101012102110231030103210341047105010001102111111201122110112031210121212211230127212001302132013"
    "3113461366130114051450142015241546157115051622174017002002201120132020202220262031204220012103210521102112212121"
    "3021632167217021002202221122172220222222372240225522012310231423702374233524532403252725412574250127032716274527"
    "0130103012302130233050306530723000310231203131314431463101320332103225325232723211333333303447347234003506352235"
    "5535143636366336333760370440174035403740534057407441204237424042604266420743454304445144644425454345704505471047"
    "1247304712504150705000510651265155511452325272520253535310542354275472540255315550562457425724604460466064602161"
    "6161176264623063366344640565526533660367216703700570077010703270527026714071127245725272007315733373607321744174"
    "0075027524753076"
)
GRID_IQ3_S = (
    "0000010002000500070010001100120014001600200021002500330040004200450047005100530060006200710074007700000101010201"
    "0401100111011501200123012701310135014401610165017201000201020502070210021302160221022502300234024202450247025102"
    "5302700273020303110315032003220331033303360344035003520367037103750300041304170421042404320440044304510470040205"
    "0405200522052605330541054505470566057305060611061306310652067106000702070407200722072607330750075407001001100210"
    "0410101011101310151017102010221031103410361054105610611072100011011103110611101114112111301133114111501152117011"
    "7611001212121512171220122412321240124312551260127212011304130713101313132113271330133413411362137013031405141214"
    "1414311433144214461450145414011510151315211530153215511520162416271644164616011703171017121721173517411762177017"
    "0020012003200520072010201220142016202120232027203020322041204320452050205220672070207320752000210221102113211721"
    "2221252131213421422151210122042207222122232230223722412253225722712274220023022305231123222324233123332342235023"
    "6623012407242024232432243524412472247524042511252225372540255325702500260226072621265526612605271127262730274327"
    "5027023011301330153017302230313033303530423044304730513063307130013103310531143121312331403160317231763100321232"
    "2032323234325032013310331433213323332733303341334333473355337333033411341634223431345234603464340135103512352535"
    "3235443556357335163641360137033720372237353700400440124020402440274032404140504070400241074111411341224130413541"
    "4341514155410142034210421542214233424042574262427042044311431343204322433143354300440244244437444044714405450745"
    "2145624513463446604610471547304743475147025010501450225040504450475052506650745001510351055112512151325172510052"
    "1152235230523652535202530753105327534453515365537353015404542054325446541255265551555355425602570457225711601360"
    "1560316033606060006120612761646112623462426255626262706200631463216340632564436462640065036534656065056640661167"
    "1367007004700770207022703670407054706270027111712471437145710172047210721672217230725172027332733573537301740574"
    "13742074507422754275027631760077"
)


def grid(text, bits, levels, width):
    raw = np.frombuffer(bytes.fromhex(text), np.uint8)
    codes = raw[:, None] >> np.arange(0, 8, bits if bits == 2 else 4, dtype=np.uint8) & ((1 << bits) - 1)
    return np.array(levels, np.float32)[codes].reshape(-1, width)


GRIDS = {
    IQ2_S: grid(GRID_IQ2_S, 2, (8, 25, 43, 0), 8),
    IQ3_XXS: grid(GRID_IQ3_XXS, 3, (4, 12, 20, 28, 36, 44, 52, 62), 4),
    IQ3_S: grid(GRID_IQ3_S, 3, (1, 3, 5, 7, 9, 11, 13, 15), 4),
}
# The sign byte of a 7-bit code: its eighth bit makes the count of minus signs even.
SIGNS7 = np.array([i | (bin(i).count("1") & 1) << 7 for i in range(128)], np.uint8)


def f16(b):
    return np.ascontiguousarray(b).view("<f2").astype(np.float32)


def bits(b, width):
    """The little-endian fields of `width` bits in each byte of b, a row's together."""
    return (b[:, :, None] >> np.arange(0, 8, width, dtype=np.uint8) & ((1 << width) - 1)).reshape(len(b), -1)


def planes(b, width):
    """Q2_K's and Q3_K's order: each 32 bytes hold the first field of 32 weights, then the next field of the next 32."""
    fields = b.reshape(len(b), -1, 1, 32) >> np.arange(0, 8, width, dtype=np.uint8)[None, None, :, None] & ((1 << width) - 1)
    return fields.reshape(len(b), 16, 16)


def decode(kind, raw):
    """The weights of blocks of 256, as llama.cpp's dequantize_row_* gives them."""
    b = np.frombuffer(raw, np.uint8).reshape(-1, BLOCK[kind])
    n = len(b)
    if kind == Q2_K:
        d, m = f16(b[:, 80:82]), f16(b[:, 82:84])
        x = (d * (b[:, :16] & 15))[..., None] * planes(b[:, 16:80], 2) - (m * (b[:, :16] >> 4))[..., None]
    elif kind == Q3_K:
        low, high = b[:, 96:104], b[:, 104:108]
        scale = np.concatenate([low & 15, low >> 4], 1) | np.concatenate([high >> s & 3 for s in (0, 2, 4, 6)], 1) << 4
        q = planes(b[:, 32:96], 2).astype(np.int8) - 4 * (1 - planes(b[:, :32], 1).astype(np.int8))
        x = (f16(b[:, 108:110]) * (scale.astype(np.float32) - 32))[..., None] * q
    else:
        d = f16(b[:, :2])
        if kind == IQ2_S:
            codes = b[:, 2:34].astype(np.uint16) | bits(b[:, 66:74], 2).astype(np.uint16) << 8
            sign, scale = b[:, 34:66], d * (bits(b[:, 74:82], 4) + np.float32(0.5)) * np.float32(0.25)
        elif kind == IQ3_S:
            codes = b[:, 2:66].astype(np.uint16) | bits(b[:, 66:74], 1).astype(np.uint16) << 8
            sign, scale = b[:, 74:106], d * (1 + 2 * bits(b[:, 106:110], 4).astype(np.float32))
        else:
            codes = b[:, 2:66]
            word = np.ascontiguousarray(b[:, 66:98]).view("<u4")
            sign = SIGNS7[(word[:, :, None] >> np.array([0, 7, 14, 21], np.uint32) & 127).reshape(n, -1)]
            scale = d * ((word >> 28).astype(np.float32) + np.float32(0.5)) * np.float32(0.5)
        x = GRIDS[kind][codes].reshape(n, 256) * (1 - 2 * bits(sign, 1).astype(np.float32))
        x = x.reshape(n, scale.shape[1], -1) * scale[..., None]
    return x.reshape(n, 256).astype(np.float32, copy=False)


def line(x):
    """For each row of 32 weights, the scale and lowest level (at most 0) of the 16 even steps that fit it best."""
    low, high = np.minimum(x.min(1), 0), np.maximum(x.max(1), 0)
    mean = x.mean(1)
    best, scale, floor = np.full(len(x), np.inf, np.float32), np.zeros(len(x), np.float32), np.zeros(len(x), np.float32)

    def codes(s, l):
        return np.clip(np.rint((x - l[:, None]) / s[:, None]), 0, 15)

    for steps in (15, 14.5, 14, 13.5, 13, 12, 11, 10, 9):
        step = (high - low) / np.float32(steps)
        step[step == 0] = 1
        for shift in (0, 0.5) if steps != 15 else (0,):
            s, l = step, np.minimum(low - np.float32(shift) * step, 0)
            for _ in range(2):  # least squares for the codes at hand
                q = codes(s, l)
                mq = q.mean(1)
                vq, cv = (q * q).mean(1) - mq * mq, (q * x).mean(1) - mq * mean
                fit = np.divide(cv, vq, out=s.copy(), where=vq > 0)
                s = np.where(fit > 0, fit, s)
                l = np.minimum(mean - s * mq, 0)
            error = ((l[:, None] + s[:, None] * codes(s, l) - x) ** 2).sum(1)
            better = error < best
            best[better], scale[better], floor[better] = error[better], s[better], l[better]
    return scale, floor


def q4_k(x):
    """Weights (rows of 256) as Q4_K blocks: `line`'s fits rounded to the format's 6-bit scales and floors, each scale
    and floor then tried one step either way."""
    n = len(x)
    x = x.reshape(n, 8, 32)
    s, l = line(x.reshape(-1, 32))
    s, m = s.reshape(n, 8), -l.reshape(n, 8)
    d, dm = ((v.max(1, keepdims=True) / 63).astype("<f2") for v in (s, m))
    df, dmf = d.astype(np.float32), dm.astype(np.float32)
    s0 = np.clip(np.rint(s / np.where(df > 0, df, 1)), 0, 63)
    best, ls, lm = np.full((n, 8), np.inf, np.float32), np.zeros((n, 8), np.float32), np.zeros((n, 8), np.float32)

    def codes(a, b):
        return np.clip(np.rint((x + b) / np.where(a > 0, a, 1)), 0, 15)

    for i in (-1, 0, 1):
        si = np.clip(s0 + i, 0, 63)
        a = (si * df)[..., None]
        m0 = np.rint((a * codes(a, m[..., None]) - x).mean(2) / np.where(dmf > 0, dmf, 1))
        for j in (-1, 0, 1):
            mj = np.clip(m0 + j, 0, 63)
            b = (mj * dmf)[..., None]
            error = ((a * codes(a, b) - b - x) ** 2).sum(2)
            better = error < best
            best[better], ls[better], lm[better] = error[better], si[better], mj[better]
    q = codes((ls * df)[..., None], (lm * dmf)[..., None]).astype(np.uint8).reshape(n, 4, 2, 32)
    ls, lm = ls.astype(np.uint8), lm.astype(np.uint8)
    return np.concatenate([d.view(np.uint8), dm.view(np.uint8), ls[:, :4] | ls[:, 4:] >> 4 << 6, lm[:, :4] | lm[:, 4:] >> 4 << 6,
                           ls[:, 4:] & 15 | (lm[:, 4:] & 15) << 4, (q[:, :, 0] | q[:, :, 1] << 4).reshape(n, 128)], 1).tobytes()


def m4_layout(kinds, sizes, values, limit):
    """The tensors --m4 re-stores as Q4_K, given each tensor's format, bytes and count of weights: the formats that gain
    the most time per added byte first (on Asteral's Splash build), each tensor while the total stays within `limit`."""
    total, chosen = sum(sizes.values()), set()
    for kind in (Q3_K, IQ2_S, IQ3_S, IQ3_XXS, Q2_K):
        for name in kinds:
            grown = values[name] // 256 * BLOCK[Q4_K] - sizes[name]
            if kinds[name] == kind and total + grown <= limit:
                total += grown
                chosen.add(name)
    return chosen


def main(src, dst, m4=None):
    with open(src, "rb") as f:
        def u(fmt):
            return struct.unpack("<" + fmt, f.read(struct.calcsize("<" + fmt)))[0]

        def string():
            return f.read(u("Q"))

        def value(kind):
            if kind == 8:
                return string()
            if kind == 9:
                item, count = u("I"), u("Q")
                if item in SCALAR:
                    f.seek(SCALAR[item] * count, 1)
                else:
                    for _ in range(count):
                        value(item)
                return None
            return f.read(SCALAR[kind])

        if f.read(4) != b"GGUF" or u("I") != 3:
            sys.exit("not a GGUF v3 file")
        tensors, pairs = u("Q"), u("Q")
        align = 32
        for _ in range(pairs):
            key = string()
            v = value(u("I"))
            if key == b"general.alignment":
                align = struct.unpack("<I", v)[0]
        head_end = f.tell()
        infos = []
        for _ in range(tensors):
            name = string()
            dims = [u("Q") for _ in range(u("I"))]
            infos.append([name, dims, u("I"), u("Q")])
        pad = lambda n: -n % align
        data = f.tell() + pad(f.tell())
        end = os.path.getsize(src) - data
        order = sorted(infos, key=lambda t: t[3])
        spans = {t[0]: (t[3], n[3] if n else end) for t, n in zip(order, order[1:] + [None])}
        table = next((t for t in infos if t[0] == b"token_embd.weight"), None)
        if table is None or table[2] != BF16 or table[1][0] % 32:
            sys.exit("the token embedding is not a BF16 table")
        values = table[1][0] * table[1][1]

        sizes = {name: stop - start for name, (start, stop) in spans.items()}
        sizes[table[0]] = values // 32 * 34
        kinds = {t[0]: t[2] for t in infos}
        chosen = set()
        if m4:
            weights = {t[0]: int(np.prod(t[1], dtype=np.int64)) for t in infos}
            for name, kind in kinds.items():  # a span may end in padding
                if kind in BLOCK:
                    sizes[name] = weights[name] // 256 * BLOCK[kind]
            chosen = m4_layout(kinds, sizes, weights, m4)
            sizes.update({name: weights[name] // 256 * BLOCK[Q4_K] for name in chosen})
        new = lambda name: Q8_0 if name == table[0] else Q4_K if name in chosen else kinds[name]

        def pieces(name):
            """A tensor's new bytes, in order; the pieces are made in parallel, a few at a time."""
            start = data + spans[name][0]
            if name == table[0]:
                left, step, make = values * 2, 64 << 20, q8_0
            elif name in chosen:
                block = BLOCK[kinds[name]]
                left, step = sizes[name] // BLOCK[Q4_K] * block, 4096 * block
                make = lambda raw: q4_k(decode(kinds[name], raw))
            else:
                left, step, make = sizes[name], 64 << 20, bytes

            def piece(at):
                raw = os.pread(f.fileno(), min(step, left - at), start + at)
                if len(raw) != min(step, left - at):
                    raise EOFError("the file ends early")
                return make(raw)

            ats = range(0, left, step)
            batch = 4 * workers if name in chosen else 1
            for i in range(0, len(ats), batch):
                yield from pool.map(piece, ats[i:i + batch])

        offset, places = 0, {}
        for name, _, _, _ in order:
            places[name] = offset
            offset += sizes[name] + pad(sizes[name])
        part = dst + ".part"
        workers = os.cpu_count() or 4
        with open(part, "wb") as o, ThreadPoolExecutor(workers) as pool:
            f.seek(0)
            o.write(f.read(head_end))
            for name, dims, _, _ in infos:
                o.write(struct.pack("<Q", len(name)) + name + struct.pack("<I", len(dims)))
                o.write(struct.pack(f"<{len(dims)}Q", *dims))
                o.write(struct.pack("<IQ", new(name), places[name]))
            o.write(b"\0" * pad(o.tell()))
            base = o.tell()
            for name, _, _, _ in order:
                assert o.tell() == base + places[name]
                for p in pieces(name):
                    o.write(p)
                assert o.tell() == base + places[name] + sizes[name]
                o.write(b"\0" * pad(o.tell() - base))
        os.replace(part, dst)


if __name__ == "__main__":
    args = sys.argv[1:]
    limit = None
    if len(args) == 4 and args[0] == "--m4" and args[1].isdigit():
        limit, args = int(args[1]), args[2:]
    if len(args) != 2:
        sys.exit(__doc__)
    main(*args, limit)
