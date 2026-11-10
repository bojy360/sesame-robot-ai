"""生成 KiCad 文件时共用的小工具：S 表达式解析、符号库读取、路径。"""
import os
import re
import uuid as _uuid

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
KICAD_DIR = os.path.join(ROOT, "kicad")
PROJECT = "sesame-distro-v4"
KICAD_APP = "/Applications/KiCad/KiCad.app/Contents"
STOCK_SYM = os.path.join(KICAD_APP, "SharedSupport/symbols")
STOCK_FP = os.path.join(KICAD_APP, "SharedSupport/footprints")
LOCAL_SYM = os.path.join(KICAD_DIR, "lib/sesame_distro.kicad_sym")
LOCAL_FP = os.path.join(KICAD_DIR, "lib/sesame_distro.pretty")

# 固定命名空间，保证每次生成的 UUID 相同，git diff 更干净
_NS = _uuid.UUID("5e5a3e00-0000-4000-8000-0000000000d4")


def uid(*parts):
    return str(_uuid.uuid5(_NS, "/".join(str(p) for p in parts)))


# ---------------------------------------------------------------------------
# S 表达式
# ---------------------------------------------------------------------------
_TOKEN = re.compile(r'\s*(\(|\)|"(?:[^"\\]|\\.)*"|[^\s()"]+)')


def parse(text):
    stack = [[]]
    for m in _TOKEN.finditer(text):
        tok = m.group(1)
        if tok == "(":
            stack.append([])
        elif tok == ")":
            done = stack.pop()
            stack[-1].append(done)
        elif tok.startswith('"'):
            stack[-1].append(Str(tok[1:-1].replace('\\"', '"')))
        else:
            stack[-1].append(tok)
    return stack[0][0]


class Str(str):
    """带引号的字符串（与裸符号区分）。"""


def find(node, key):
    return [c for c in node if isinstance(c, list) and c and c[0] == key]


def first(node, key):
    r = find(node, key)
    return r[0] if r else None


def block_text(text, start):
    """从 text[start] 的 '(' 开始，返回匹配的完整块。"""
    depth, q = 0, False
    i = start
    while i < len(text):
        c = text[i]
        if c == '"' and text[i - 1] != "\\":
            q = not q
        elif not q:
            if c == "(":
                depth += 1
            elif c == ")":
                depth -= 1
                if depth == 0:
                    return text[start:i + 1]
        i += 1
    raise ValueError("unbalanced")


_lib_cache = {}


def lib_file(nick):
    if nick == "sesame_distro":
        return LOCAL_SYM
    return os.path.join(STOCK_SYM, nick + ".kicad_sym")


def symbol_text(lib_id):
    """返回库中符号的原始文本（顶层名字改成 lib:name，嵌入原理图用）。"""
    nick, name = lib_id.split(":")
    path = lib_file(nick)
    if path not in _lib_cache:
        _lib_cache[path] = open(path, encoding="utf-8").read()
    text = _lib_cache[path]
    m = re.search(r'\(symbol "' + re.escape(name) + r'"', text)
    if not m:
        raise KeyError(lib_id)
    blk = block_text(text, m.start())
    if "(extends" in blk:
        raise ValueError(f"{lib_id} uses extends; pick another symbol")
    return blk.replace(f'(symbol "{name}"', f'(symbol "{lib_id}"', 1)


def symbol_pins(lib_id):
    """{引脚号: (x, y, angle)}，库坐标（y 向上）。"""
    tree = parse(symbol_text(lib_id))
    pins = {}

    def walk(n):
        for c in n:
            if isinstance(c, list) and c:
                if c[0] == "pin":
                    at = first(c, "at")
                    num = first(c, "number")[1]
                    pins[str(num)] = (float(at[1]), float(at[2]), float(at[3]) if len(at) > 3 else 0.0)
                else:
                    walk(c)
    walk(tree)
    return pins


def symbol_bbox(lib_id):
    tree = parse(symbol_text(lib_id))
    xs, ys = [], []

    def walk(n):
        for c in n:
            if isinstance(c, list) and c:
                if c[0] in ("xy", "start", "end", "center") and len(c) >= 3:
                    try:
                        xs.append(float(c[1])); ys.append(float(c[2]))
                    except ValueError:
                        pass
                elif c[0] == "pin":
                    at = first(c, "at")
                    xs.append(float(at[1])); ys.append(float(at[2]))
                    continue
                if c[0] != "property":
                    walk(c)
    walk(tree)
    if not xs:
        return (-2.54, -2.54, 2.54, 2.54)
    return (min(xs), min(ys), max(xs), max(ys))
