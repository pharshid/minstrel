From tools/ios8/full-native, run the production metadata reader against the OPF fixture with

```sh
cc -Wall -Wextra -Werror RBCatalogFields.c tests/catalog-fields.c $(pkg-config --cflags --libs libxml-2.0) -o /tmp/catalog-fields-test
/tmp/catalog-fields-test tests/catalog-fields.opf
```

The catalog keeps up to 32 distinct labels per field, each up to 1024 UTF-8 bytes. Each Dublin Core subject is one tag, including any punctuation. Language values retain the publisher's spelling. Series come from Calibre series metadata or EPUB collections explicitly refined as series. The reader considers up to 32 series refinements in the package metadata. Series sort uses the first declared series, then title and path. Volume numbers and custom vocabulary aliases are outside this slice.

Each search scope uses a literal case- and accent-insensitive substring. An empty scoped search lists books that declare that field. All also searches title, author and path. The catalog reads organization fields during its existing bounded OPF scan. An older cached record is refreshed once on discovery. Subsequent scans reuse the record under the same file fingerprint.

The host fixture also checks foreign metadata sections, foreign metadata elements and attributes, foreign series refinements, whitespace around collection-type values, and wholly unqualified legacy packages. Container/package/section/manifest/spine namespace checks are shared with the reader through RBPackageProperties.h. Catalog fieldsVersion 2 forces a one-time rescan of older derived records without changing reading positions or listening-summary keys. Cached organization fields are type-checked before reuse.

The generated native catalog fixtures include foreign rootfiles, title/creator metadata, manifest items and spine references. RBLibraryValidation additionally checks declared tag/language/series extraction, scoped searches, series ordering, and preservation of row progress and selection. These native checks need execution on the iPad; host field-parser tests do not exercise UIKit or the Objective-C catalog database.
