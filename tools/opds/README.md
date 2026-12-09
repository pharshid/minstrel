# Offline OPDS publication catalogs

Import parse from catalog.py on Python 3.7+ and pass UTF-8 feed bytes and the absolute feed URL. The immutable Catalog contains publication titles and acquisition links in document order. Relative references support Atom xml:base. Only HTTP(S) acquisition URLs without authority credentials are accepted. Parsing performs no I/O. CatalogError rejects malformed or unsupported input.

This subset reads OPDS 1.2 Atom entries and OPDS 2.0 top-level publications with plain string titles. Navigation, groups, localized title objects and indirect acquisitions are outside the model. Limits are 256 KiB per feed, depth 32, 256 publications, 64 links per publication, 64 relations per link and 4096 characters per modeled string or URL. Feed-size bounds apply before decoding. XML DTDs are rejected.

Run host fixtures with `python3 -m unittest discover -s tools/opds`. This standalone reference layer has no native build dependency. Native integration, catalog connection, transport and redirect validation, downloads, storage and reader UI still need implementation.
