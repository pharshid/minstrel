"""Offline OPDS publication-feed reader. Input is bounded UTF-8 bytes."""
import json
import re
from dataclasses import dataclass
from urllib.parse import urljoin, urlsplit
from xml.etree import ElementTree as ET

MAX_BYTES = 262144
MAX_ITEMS = 256
MAX_LINKS = 64
MAX_DEPTH = 32
ACQUIRE = "http://opds-spec.org/acquisition"
ATOM = "{http://www.w3.org/2005/Atom}"
BASE = "{http://www.w3.org/XML/1998/namespace}base"


class CatalogError(ValueError):
    pass


@dataclass(frozen=True)
class Acquisition:
    url: str
    media_type: str
    relation: str


@dataclass(frozen=True)
class Publication:
    title: str
    acquisitions: tuple


@dataclass(frozen=True)
class Catalog:
    title: str
    publications: tuple


def string(value):
    if not isinstance(value, str) or not value.strip() or len(value) > 4096:
        raise CatalogError("expected nonempty string of at most 4096 characters")
    return value


def sequence(value, limit):
    if not isinstance(value, list) or len(value) > limit:
        raise CatalogError(f"expected array of at most {limit} elements")
    return value


def resolve(base, ref):
    ref = string(ref)
    if any(c.isspace() or ord(c) < 32 or ord(c) == 127 for c in ref) or "\\" in ref:
        raise CatalogError("invalid URL character")
    url = urljoin(base, ref)
    parts = urlsplit(url)
    if (parts.scheme not in ("http", "https") or not parts.hostname
            or parts.username is not None or len(url) > 4096):
        raise CatalogError("expected credential-free HTTP(S) URL")
    _ = parts.port  # validates syntax and range
    return url


def acquisitions(links, base):
    result = []
    for link in sequence(links, MAX_LINKS):
        rel = link.get("rel", [])
        for r in sequence([rel] if isinstance(rel, str) else rel, MAX_LINKS):
            if string(r) == ACQUIRE or r.startswith(ACQUIRE + "/"):
                result.append(Acquisition(resolve(base, link["href"]),
                                          string(link["type"]), r))
                break
    return tuple(result)


def check_depth(root):
    pending = [(root, 1)]
    while pending:
        node, depth = pending.pop()
        if depth > MAX_DEPTH:
            raise CatalogError("nesting exceeds 32 levels")
        children = node.values() if isinstance(node, dict) else node
        if isinstance(node, (dict, list, ET.Element)):
            pending.extend((child, depth + 1) for child in children)


def parse(data, base_url):
    """Return a Catalog or raise CatalogError. base_url is the feed URL."""
    try:
        if not isinstance(data, bytes) or len(data) > MAX_BYTES:
            raise CatalogError("expected at most 262144 input bytes")
        base = resolve("", base_url)
        source = data.decode("utf-8-sig")
        if source.lstrip().startswith("<"):
            if "\x00" in source or re.search(r"<!\s*(DOCTYPE|ENTITY)", source, re.I):
                raise CatalogError("DTD and entity declarations are forbidden")
            root = ET.fromstring(source)
            check_depth(root)
            if root.tag != ATOM + "feed":
                raise CatalogError("expected Atom feed")
            base = resolve(base, root.get(BASE, base))
            items = []
            for entry in sequence(root.findall(ATOM + "entry"), MAX_ITEMS):
                entry_base = resolve(base, entry.get(BASE, base))
                links = []
                for el in sequence(entry.findall(ATOM + "link"), MAX_LINKS):
                    link = dict(el.attrib)
                    if BASE in link and "href" in link:
                        link["href"] = resolve(resolve(entry_base, link[BASE]), link["href"])
                    links.append(link)
                items.append(Publication(string(entry.findtext(ATOM + "title")),
                                         acquisitions(links, entry_base)))
            return Catalog(string(root.findtext(ATOM + "title")), tuple(items))
        root = json.loads(source, parse_constant=reject_constant)
        check_depth(root)
        pubs = sequence(root.get("publications", []), MAX_ITEMS)
        return Catalog(string(root["metadata"]["title"]), tuple(
            Publication(string(p["metadata"]["title"]), acquisitions(p["links"], base))
            for p in pubs))
    except CatalogError:
        raise
    except (ValueError, KeyError, TypeError, AttributeError, RecursionError, ET.ParseError) as exc:
        raise CatalogError(f"invalid catalog: {exc}") from exc


def reject_constant(value):
    raise CatalogError("invalid JSON number")
