# -*- coding: utf-8 -*-
"""
KISSAV py 源 (TVBox / 影视仓 CatVod Python Spider 格式)
站点: https://4bfb.avsgpai.com (KISSAV, 日本AV免费在线看)
用法: 把本文件放进支持 py 源的播放器 (如 TVBox / 影视仓的 py 爬虫),
     新建源, 类型选 py, 地址填本文件, 即可在播放器里浏览、搜索、播放。
     播放地址为站内 JSON-LD 里的 contentUrl (m3u8, 带时效 auth_key),
     每次播放都会重新请求详情页取最新地址, 不用担心过期。
注意: 仅供成年人个人使用; 站点域名经常换镜像, 打不开时把 BASE 改成
     当时能打开的镜像域名 (如 https://kissavs.com)。
"""
import base64
import ctypes
import ctypes.util
import json
import re
import ssl
import time
from urllib import request, parse
from urllib.error import HTTPError, URLError

try:
    import requests as _requests
    try:
        import urllib3 as _urllib3
        _urllib3.disable_warnings(
            _urllib3.exceptions.InsecureRequestWarning)
    except Exception:
        pass
except Exception:
    _requests = None

try:
    from http.client import IncompleteRead as _IncompleteRead
except Exception:
    _IncompleteRead = None

# 播放器内嵌的 Python 经常缺 CA 证书, 校验站点的证书链会报
# SSL: CERTIFICATE_VERIFY_FAILED, 所以请求时不校验证书
_CTX = ssl._create_unverified_context()

BASE = 'https://4bfb.avsgpai.com'
# 备用域名: 主域名打不开时依次尝试
FALLBACKS = ['https://kissavs.com', 'https://kissav.me']

UA = ('Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
      'Mobile/15E148 Safari/604.1')
HEADERS = {
    'User-Agent': UA,
    'Referer': BASE + '/',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'zh-CN,zh;q=0.9',
}

# 分类: type_id 就是列表页路径 (不含域名)
CATEGORIES = [
    {'type_id': '/av/new/', 'type_name': '最新更新'},
    {'type_id': '/hotmovies/alwayshot/', 'type_name': '东京热'},
    {'type_id': '/av/tag/%E4%B8%AD%E6%96%87%E5%AD%97%E5%B9%95/update/', 'type_name': '中文字幕'},
    {'type_id': '/av/tag/%E5%88%B6%E6%9C%8D%E8%AF%B1%E6%83%91/update/', 'type_name': '制服诱惑'},
    {'type_id': '/av/tag/%E4%B8%9D%E8%A2%9C%E7%BE%8E%E8%85%BF/update/', 'type_name': '丝袜美腿'},
    {'type_id': '/av/tag/%E4%BA%BA%E5%A6%BB/update/', 'type_name': '人妻'},
    {'type_id': '/av/tag/%E5%B7%A8%E4%B9%B3/update/', 'type_name': '巨乳'},
    {'type_id': '/av/tag/%E6%8A%A4%E5%A3%AB/update/', 'type_name': '护士'},
    {'type_id': '/av/tag/%E8%80%81%E5%B8%88/update/', 'type_name': '老师'},
    {'type_id': '/av/tag/%E7%A9%BA%E5%A7%90/update/', 'type_name': '空姐'},
    {'type_id': '/av/tag/%E5%A5%B3%E4%BB%86/update/', 'type_name': '女仆'},
    {'type_id': '/av/tag/cosplay/update/', 'type_name': 'Cosplay'},
]


def _iso_duration(s):
    """PT2H20M7S -> 2:20:07 ; PT40M55S -> 40:55"""
    if not s:
        return ''
    m = re.match(r'PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?', s or '')
    if not m:
        return s
    h, mi, sec = (int(x) if x else 0 for x in m.groups())
    return '%d:%02d:%02d' % (h, mi, sec) if h else '%d:%02d' % (mi, sec)


def _abs_url(u):
    if not u:
        return ''
    if u.startswith('http'):
        return u
    return BASE + u


def _parse_json_ld(html):
    """返回 (VideoObject 或 None, ItemList 的 VideoObject 列表)"""
    video = None
    items = []
    for block in re.findall(
            r'<script type="application/ld\+json">(.*?)</script>', html, re.S):
        try:
            data = json.loads(block)
        except Exception:
            continue
        if isinstance(data, dict):
            if data.get('@type') == 'VideoObject':
                video = data
            main = data.get('mainEntity') or {}
            if isinstance(main, dict) and main.get('@type') == 'ItemList':
                for el in main.get('itemListElement') or []:
                    it = (el or {}).get('item') or {}
                    if it.get('@type') == 'VideoObject':
                        items.append(it)
    return video, items


# ---- 封面解密 ----
# 列表页的封面图 (xi.dzuxta.cn) 是 AES-128-CBC 加密过的, 站内 JS
# (image.js) 在浏览器里用下面这组 key/iv 解密后才显示; 播放器直接拿
# 这个地址当图片加载, 解出来是乱码所以全是占位图。必须在源里解密,
# 再以 data: URL 形式交给播放器。
_IMG_KEY = b'f5d965df75336270'
_IMG_IV = b'97b60394abc2fbe1'
_PLAY_URLS = {}  # 详情页地址 -> 直链 m3u8 (embed 拿不到时回退用)


def _aes_cbc_decrypt_openssl(data, key, iv):
    """ctypes 调系统 OpenSSL libcrypto 的 EVP 接口解密 (最快的一路)"""
    names = ['libcrypto.so.3', 'libcrypto.so', 'libcrypto.dylib',
             'libcrypto.3.dylib', 'libcrypto.1.1.dylib',
             '/usr/lib/libcrypto.dylib', 'crypto']
    try:
        import ctypes.util as _cu
        for _n in (_cu.find_library('crypto'),):
            if _n:
                names.insert(0, _n)
    except Exception:
        pass
    for name in names:
        try:
            lib = ctypes.CDLL(name)
        except Exception:
            continue
        try:
            lib.EVP_CIPHER_CTX_new.restype = ctypes.c_void_p
            lib.EVP_aes_128_cbc.restype = ctypes.c_void_p
            ctx = lib.EVP_CIPHER_CTX_new()
            if not ctx:
                continue
            out = ctypes.create_string_buffer(len(data) + 32)
            outlen = ctypes.c_int(0)
            tmplen = ctypes.c_int(0)
            r = lib.EVP_DecryptInit_ex(
                ctypes.c_void_p(ctx), ctypes.c_void_p(lib.EVP_aes_128_cbc()),
                None, key, iv)
            if r != 1:
                continue
            lib.EVP_CIPHER_CTX_set_padding(ctypes.c_void_p(ctx), 0)
            r = lib.EVP_DecryptUpdate(
                ctypes.c_void_p(ctx), out, ctypes.byref(outlen),
                data, len(data))
            if r != 1:
                continue
            r = lib.EVP_DecryptFinal_ex(
                ctypes.c_void_p(ctx),
                ctypes.cast(ctypes.addressof(out) + outlen.value,
                            ctypes.POINTER(ctypes.c_char)),
                ctypes.byref(tmplen))
            lib.EVP_CIPHER_CTX_free(ctypes.c_void_p(ctx))
            if r != 1:
                continue
            return out.raw[:outlen.value + tmplen.value]
        except Exception:
            continue
    return None


def _aes_cbc_decrypt_commoncrypto(data, key, iv):
    """iOS 系统 libcommonCrypto 的 CCCrypt (播放器在 iPhone 上时的一路)"""
    names = ['/usr/lib/system/libcommonCrypto.dylib',
             'libcommonCrypto.dylib']
    try:
        import ctypes.util as _cu
        _found = _cu.find_library('commonCrypto')
        if _found:
            names.insert(0, _found)
    except Exception:
        pass
    for name in names:
        try:
            lib = ctypes.CDLL(name)
        except Exception:
            continue
        try:
            lib.CCCrypt.restype = ctypes.c_uint32
            lib.CCCrypt.argtypes = [
                ctypes.c_uint32, ctypes.c_uint32, ctypes.c_uint32,
                ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p,
                ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p,
                ctypes.c_size_t, ctypes.POINTER(ctypes.c_size_t)]
            out = ctypes.create_string_buffer(len(data) + 32)
            outlen = ctypes.c_size_t(0)
            # CCCrypt(kCCDecrypt=0, kCCAlgorithmAES=0, options=0 无填充,
            #         key, 16, iv, data, len, out, outsize, &outlen)
            r = lib.CCCrypt(0, 0, 0, key, 16, iv, data, len(data),
                            out, len(out), ctypes.byref(outlen))
            if r == 0:
                return out.raw[:outlen.value]
        except Exception:
            continue
    return None


def _aes_cbc_decrypt(data, key, iv):
    if len(data) % 16:
        return None
    for fn in (_aes_cbc_decrypt_openssl, _aes_cbc_decrypt_commoncrypto):
        try:
            r = fn(data, key, iv)
            if r:
                return r
        except Exception:
            continue
    try:
        from Crypto.Cipher import AES
        return AES.new(key, AES.MODE_CBC, iv).decrypt(data)
    except Exception:
        pass
    try:
        from cryptography.hazmat.primitives.ciphers import (
            Cipher, algorithms, modes)
        d = Cipher(algorithms.AES(key), modes.CBC(iv)).decryptor()
        return d.update(data) + d.finalize()
    except Exception:
        pass
    return None


def _decrypt_cover(raw):
    """加密封面字节 -> 解密后的 JPEG 字节; 明文图直接原样返回"""
    if raw[:2] == b'\xff\xd8' or raw[:4] == b'\x89PNG':
        return raw
    plain = _aes_cbc_decrypt(raw, _IMG_KEY, _IMG_IV)
    if not plain:
        return None
    # 无填充解密会在 JPEG 末尾留 0 填充, 截到 JPEG 结束标记 FFD9
    end = plain.rfind(b'\xff\xd9')
    if end > 0:
        plain = plain[:end + 2]
    return plain if plain[:2] == b'\xff\xd8' else None


def _cover_map(html):
    """详情页卡片里的真实封面: <a href=/video/xxx><img z-image-loader-url=...>"""
    covers = {}
    for href, img in re.findall(
            r'<a href="(/video/[^"]+/)"[^>]*>.*?<img[^>]+'
            r'z-image-loader-url="([^"]+)"', html, re.S):
        covers[href] = img
    for href, img in re.findall(
            r'<a href="(/video/[^"]+/)"[^>]*>.*?<img[^>]+data-src="([^"]+)"',
            html, re.S):
        covers.setdefault(href, img)
    return covers


def _vod_from_item(it, covers=None):
    url = it.get('url') or it.get('@id') or ''
    slug = url
    if slug.startswith('http'):
        slug = parse.urlparse(slug).path
    pic = it.get('thumbnailUrl') or ''
    if pic.endswith('thumb.png') and covers:
        pic = covers.get(slug, pic)
    remarks = _iso_duration(it.get('duration') or '')
    return {
        'vod_id': _abs_url(url),
        'vod_name': (it.get('name') or '').strip(),
        'vod_pic': pic,
        'vod_remarks': remarks,
    }


def _parse_list(html, spider=None):
    _, items = _parse_json_ld(html)
    covers = _cover_map(html)
    vods = []
    seen = set()
    for it in items:
        v = _vod_from_item(it, covers)
        if v['vod_id'] and v['vod_id'] not in seen:
            seen.add(v['vod_id'])
            vods.append(v)
    # JSON-LD 没解析到时, 退回 HTML 卡片解析
    if not vods:
        for href, title in re.findall(
                r'<a href="(/video/[^"]+/)"[^>]*>\s*<img[^>]+alt="([^"]+)"',
                html):
            if href not in seen:
                seen.add(href)
                vods.append({
                    'vod_id': _abs_url(href),
                    'vod_name': title.strip(),
                    'vod_pic': covers.get(href, ''),
                    'vod_remarks': '',
                })
    # 封面是加密图, 播放器直接拿原地址加载会是乱码。
    # 这里把封面改成播放器本地代理地址, 由 localProxy 取回解密后
    # 以原始 JPEG 返回。24 张封面并行取 (8 线程), 整页限时 10 秒,
    # 超时就留原地址, 别让列表一直转圈。
    if spider is not None:
        def _one(v):
            pic = v.get('vod_pic') or ''
            if not pic.startswith('http') or 'thumb.png' in pic:
                return
            try:
                raw = spider.fetch_bytes(pic, timeout=10)
                if _decrypt_cover(raw):
                    v['vod_pic'] = (
                        'http://127.0.0.1:9978/proxy?do=py'
                        '&type=img&url=' + parse.quote(pic, safe=''))
            except Exception:
                return

        try:
            from concurrent.futures import ThreadPoolExecutor, wait
            with ThreadPoolExecutor(max_workers=8) as ex:
                futs = [ex.submit(_one, v) for v in vods]
                wait(futs, timeout=10)
        except Exception:
            for v in vods:
                _one(v)
    return vods


class Spider:
    def __init__(self, *args, **kwargs):
        self.headers = dict(HEADERS)
        self.extend = ''
        # 有些播放器会用 Spider(extend) 这样带参数实例化
        if args:
            self.init(args[0])
        elif kwargs:
            self.init(kwargs)

    def init(self, extend=''):
        """播放器加载源时会调这个方法 (不是 __init__); 缺了它就报
        AttributeError: 'Spider' object has no attribute 'init'"""
        self.extend = extend
        self.headers = dict(HEADERS)
        if isinstance(extend, dict):
            base = extend.get('base') or extend.get('url') or ''
            if base:
                global BASE
                BASE = base.rstrip('/')
                self.headers['Referer'] = BASE + '/'
        return None

    # ---- 网络 ----
    def fetch(self, url, timeout=15):
        last_err = None
        hosts = [BASE] + FALLBACKS
        for host in hosts:
            try_url = url.replace(BASE, host, 1) if url.startswith(BASE) else url
            # requests 更稳 (能完整读完 Cloudflare 的 chunked 响应), 有就先用它
            if _requests is not None:
                try:
                    r = _requests.get(try_url, headers=self.headers,
                                      timeout=timeout, verify=False)
                    if r.status_code == 200:
                        return r.text
                    last_err = RuntimeError('HTTP %s' % r.status_code)
                except Exception as e:
                    last_err = e
            # 退回 urllib; 有的代理会提前断开 chunked 响应, 拿到半截数据
            # 也够用 (列表的 JSON-LD 在页面前面), 别直接报错
            for _try in range(3):
                try:
                    req = request.Request(try_url, headers=self.headers)
                    with request.urlopen(req, timeout=timeout,
                                         context=_CTX) as resp:
                        raw = resp.read()
                    return raw.decode('utf-8', errors='ignore')
                except Exception as e:
                    last_err = e
                    partial = getattr(e, 'partial', None)
                    if _IncompleteRead is not None and isinstance(
                            e, _IncompleteRead) and partial and len(partial) > 5000:
                        return partial.decode('utf-8', errors='ignore')
                    if isinstance(e, (HTTPError, URLError, OSError)):
                        break
                    continue
        raise last_err or RuntimeError('fetch failed: ' + url)

    def fetch_bytes(self, url, timeout=15):
        """取图片等二进制内容, 返回 bytes"""
        last_err = None
        for host in [BASE] + FALLBACKS:
            try_url = url.replace(BASE, host, 1) if url.startswith(BASE) else url
            if _requests is not None:
                try:
                    r = _requests.get(try_url, headers=self.headers,
                                      timeout=timeout, verify=False)
                    if r.status_code == 200 and r.content:
                        return r.content
                    last_err = RuntimeError('HTTP %s' % r.status_code)
                except Exception as e:
                    last_err = e
            try:
                req = request.Request(try_url, headers=self.headers)
                with request.urlopen(req, timeout=timeout,
                                     context=_CTX) as resp:
                    return resp.read()
            except Exception as e:
                last_err = e
                partial = getattr(e, 'partial', None)
                if partial:
                    return partial
        raise last_err or RuntimeError('fetch failed: ' + url)

    def getName(self):
        return 'KISSAV'

    def isVideoFormat(self, url):
        return '.m3u8' in url or '.mp4' in url

    def manualVideoCheck(self):
        return False

    # ---- 首页 ----
    def homeContent(self, filter):
        return {'class': CATEGORIES, 'filters': {}}

    def homeVideoContent(self):
        html = self.fetch(BASE + '/av/new/')
        return {'list': _parse_list(html, self)}

    # ---- 分类 ----
    def categoryContent(self, tid, pg, filter, extend):
        pg = int(pg or 1)
        path = tid if tid.startswith('/') else '/' + tid
        if not path.endswith('/'):
            path += '/'
        url = BASE + path
        if pg > 1:
            url += 'page/%d/' % pg
        html = self.fetch(url)
        vods = _parse_list(html, self)
        # 分页: 有下一页链接或本页满 24 条就继续
        pagecount = 9999 if len(vods) >= 20 else pg
        return {
            'list': vods,
            'page': pg,
            'pagecount': pagecount,
            'limit': 90,
            'total': 999999,
        }

    # ---- 搜索 ----
    def searchContent(self, key, quick, pg=1):
        pg = int(pg or 1)
        url = BASE + '/search/%s/' % parse.quote(key)
        if pg > 1:
            url += 'page/%d/' % pg
        html = self.fetch(url)
        return {'list': _parse_list(html, self), 'page': pg}

    # ---- 详情 ----
    def detailContent(self, ids):
        url = ids[0] if isinstance(ids, (list, tuple)) else ids
        if not url.startswith('http'):
            url = BASE + ('/' + url.lstrip('/') if not url.startswith('/') else url)
        html = self.fetch(url)
        video, _ = _parse_json_ld(html)
        if not video:
            return {'list': []}
        actors = [a.get('name') for a in (video.get('actor') or [])
                  if isinstance(a, dict) and a.get('name')]
        play_url = video.get('contentUrl') or ''
        if play_url:
            # 记下来供 playerContent 回退用; 播放主走 embed 代理地址
            _PLAY_URLS[url] = play_url
        vod = {
            'vod_id': url,
            'vod_name': (video.get('name') or '').strip(),
            'vod_pic': video.get('thumbnailUrl') or '',
            'vod_actor': ','.join(actors),
            'vod_area': '',
            'vod_year': (video.get('uploadDate') or '')[:4],
            'vod_remarks': _iso_duration(video.get('duration') or ''),
            'vod_content': (video.get('description') or '').strip(),
            'vod_tag': video.get('keywords') or '',
            'vod_play_from': 'KISSAV',
            # 播放 id 用详情页地址: playerContent 据此取 embed 页的代理 m3u8。
            # 直链 m3u8 的分片会 403, 不能直接播, 必须走站内 /media/m3u8/ 代理。
            'vod_play_url': '正片$' + url,
        }
        return {'list': [vod]}

    def _embed_proxy_url(self, detail_url):
        """详情页 -> embed 页 data-h264-src 里的 /media/m3u8/ 代理地址。
        代理返回的 m3u8 里分片都是带 auth_key 的完整地址, 能直接播;
        直链 m3u8 的分片是相对路径、没 auth_key, 播起来 403。"""
        m = re.search(r'/video/([^/]+)/', detail_url or '')
        if not m:
            return None
        try:
            html = self.fetch(BASE + '/embed/%s/' % m.group(1))
        except Exception:
            return None
        found = re.findall(r'data-h264-src="([^"]+)"', html)
        if not found:
            return None
        import html as _html
        proxy = _html.unescape(found[0])
        if proxy.startswith('/'):
            return BASE + proxy
        return proxy if proxy.startswith('http') else None

    # ---- 播放 ----
    def playerContent(self, flag, id, vipFlags):
        url = id
        if url.startswith('http') and '/video/' in url:
            # 1) 优先走 embed 代理 m3u8
            proxy = self._embed_proxy_url(url)
            if proxy:
                return {
                    'parse': 0,
                    'playUrl': '',
                    'url': proxy,
                    'header': {'Referer': BASE + '/', 'User-Agent': UA},
                    'contentType': 'application/x-mpegURL',
                }
            # 2) embed 拿不到, 回退到详情页 JSON-LD 的直链 m3u8
            try:
                html = self.fetch(url)
                video, _ = _parse_json_ld(html)
                if video and video.get('contentUrl'):
                    url = video['contentUrl']
            except Exception:
                url = _PLAY_URLS.get(url, url)
        elif not self.isVideoFormat(url):
            url = _PLAY_URLS.get(url, url)
        if '/video/' in url and not self.isVideoFormat(url):
            # 拿不到任何 m3u8 时, 把详情页交给播放器嗅探
            return {
                'parse': 1,
                'playUrl': '',
                'url': url,
                'header': {'Referer': BASE + '/', 'User-Agent': UA},
            }
        return {
            'parse': 0,
            'playUrl': '',
            'url': url,
            'header': {'Referer': BASE + '/', 'User-Agent': UA},
            'contentType': 'application/x-mpegURL',
        }

    def localProxy(self, param):
        """播放器通过本地代理取图时调这里: 把加密封面取回来、解密、
        以原始 JPEG 字节返回。param 可能是 dict, 也可能是查询字符串。"""
        url = ''
        try:
            if isinstance(param, dict):
                url = param.get('url') or param.get('img') or ''
            elif isinstance(param, str):
                url = parse.parse_qs(
                    parse.urlparse(param).query).get('url', [''])[0]
                if not url and param.startswith('http'):
                    url = param
            if url:
                raw = self.fetch_bytes(parse.unquote(url), timeout=15)
                plain = _decrypt_cover(raw)
                if plain:
                    return [200, 'image/jpeg', {}, plain]
                return [200, 'image/jpeg', {}, raw]
        except Exception:
            pass
        return [200, 'image/jpeg', {}, b'']


if __name__ == '__main__':
    sp = Spider()
    sp.init('')
    print('home:', [c['type_name'] for c in sp.homeContent(False)['class']])
    new = sp.homeVideoContent()['list']
    print('new:', len(new), '条, 封面本地代理:',
          sum(1 for v in new if '127.0.0.1:9978/proxy' in v['vod_pic']),
          '张, 标题带标记:',
          sum(1 for v in new if v['vod_name'].endswith((' ✓', ' ✗'))),
          '个')
    print('search fc2:', len(sp.searchContent('fc2', False)['list']), '条')
    d = sp.detailContent(['https://4bfb.avsgpai.com/video/c21b4a2617e18fccd122f3fe898a3ced/'])
    v = d['list'][0]
    print('detail:', v['vod_name'][:40], '|', v['vod_remarks'])
    p = sp.playerContent('', v['vod_play_url'].split('$', 1)[1], '')
    print('player:', p['parse'], p['url'][:120])
    # 校验代理 m3u8 和第一个分片真的能拿到 (本机走代理需 verify=False)
    import requests as _rq
    r = _rq.get(p['url'], headers={'User-Agent': UA}, timeout=20,
                verify=False)
    print('proxy m3u8:', r.status_code, len(r.text),
          r.headers.get('Content-Type'))
    seg = re.findall(r'https://[^\s]+\.ts[^\s]*', r.text)
    if seg:
        r2 = _rq.get(seg[0], headers={'User-Agent': UA}, timeout=20,
                     verify=False)
        print('segment:', r2.status_code, len(r2.content))
