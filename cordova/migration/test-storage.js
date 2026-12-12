'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');
const transfer = require('./legacy-storage.js');

class Storage {
    data = new Map();
    writes = 0;
    get length() { return this.data.size; }
    key(index) { return [...this.data.keys()][index] ?? null; }
    getItem(key) { return this.data.get(key) ?? null; }
    setItem(key, value) { this.writes++; this.data.set(key, String(value)); }
    removeItem(key) { this.writes++; this.data.delete(key); }
}

function example() {
    const source = new Storage();
    const context = vm.createContext({window: {localStorage: source}});
    for (const name of ['rb.storage.js', 'rb.app.js']) {
        const file = path.join(__dirname, '../src_minstrel/www/js', name);
        vm.runInContext(fs.readFileSync(file, 'utf8'), context, {filename: name});
    }
    const {Storage: legacy, App: app} = context.RB;
    const keys = legacy.Keys;
    const book = {id: 'd1260b62', absolutePath: '/storage/Books/کتاب.epub',
        relativePath: 'Books/کتاب.epub', mainFormat: 'epub', formats: {epub: {metadata: {}}}};
    legacy.setDictionary(keys.LIBRARY_BOOKS, {[book.id]: book});
    legacy.set(keys.UI_LANGUAGE, 'ja');
    legacy.set(keys.EPUB_RUN_JAVASCRIPT, true);
    legacy.setArray(keys.SCAN_DIRECTORIES, ['/storage/Books']);
    app.saveItemData(book.id, ['static'], book);
    app.saveItemData(book.id, ['position', 'epub'], {assetHref: 'c.xhtml', assetAnchor: 'p',
        assetMOID: 'm', pagination: 'reflowable-paginate', currentpage: 0, currentscroll: 83});
    app.saveItemData(book.id, ['position', 'cbz'], {image: 12});
    app.saveItemData(book.id, ['position', 'abz'], {track: 7, seekTo: 1.125});
    app.saveItemData(book.id, ['settings', 'epub'], {custom: false});
    app.saveItemData(book.id, ['bookmarks'], [{label: '📚 é'}]);
    app.saveItemData('abc', ['unrecognized'], {future: [null, 4]});
    source.setItem('app_unrelated_key', 'excluded');
    return {source, keys, book, text: transfer.exportLegacy(source, keys)};
}

test('exports real reader data without writing the source or including unrelated keys', () => {
    const {source, keys, book, text} = example();
    const before = [...source.data], writes = source.writes;
    assert.equal(transfer.exportLegacy(source, keys), text);
    assert.deepEqual([...source.data], before);
    assert.equal(source.writes, writes);
    assert.deepEqual(new Map(JSON.parse(text).entries), new Map(before.filter(([k]) => k !== 'app_unrelated_key')));
    const {items, books, settings} = transfer.inspect(text);
    assert.deepEqual(books[book.id], book);
    assert.deepEqual(items[book.id].static, book);
    assert.equal(items[book.id].position.epub.assetMOID, 'm');
    assert.equal(items[book.id].position.epub.currentpage, 0);
    assert.equal(items[book.id].position.cbz.image, 12);
    assert.equal(items[book.id].position.abz.seekTo, 1.125);
    assert.equal(items[book.id].settings.epub.custom, false);
    assert.equal(items[book.id].bookmarks[0].label, '📚 é');
    assert.deepEqual(items.abc.unrecognized.future, [null, 4]);
    assert.equal(settings.app_language_key, 'ja');
    assert.equal(settings.app_reader_run_javascript_key, 'true');
});

test('one commit, deterministic duplicate handling, guarded replacement and undo', () => {
    const {source, keys, text} = example();
    const dest = new Storage();
    dest.setItem(keys.UI_LANGUAGE, 'de');
    assert.equal(transfer.importSnapshot(dest, text), true);
    assert.equal(transfer.importSnapshot(dest, text), false);
    assert.equal(dest.writes, 2);
    assert.equal(dest.getItem(keys.EPUB_RUN_JAVASCRIPT), null);
    source.setItem(keys.UI_LANGUAGE, 'it');
    const changed = transfer.exportLegacy(source, keys);
    assert.throws(() => transfer.importSnapshot(dest, changed), /Review/);
    assert.equal(transfer.importSnapshot(dest, changed, text), true);
    assert.equal(transfer.rollback(dest, text), false);
    assert.equal(transfer.rollback(dest, changed), true);
    assert.equal(transfer.current(dest), text);
    assert.equal(transfer.rollback(dest, changed), false);
    assert.equal(transfer.rollback(dest, text), true);
    assert.deepEqual([...dest.data], [[keys.UI_LANGUAGE, 'de']]);
});

test('interruption before commit leaves old snapshot, lost acknowledgement is retryable', () => {
    const {source, keys, text} = example();
    const dest = new Storage();
    transfer.importSnapshot(dest, text);
    source.setItem(keys.UI_LANGUAGE, 'fr');
    const next = transfer.exportLegacy(source, keys);
    dest.setItem = () => { throw new Error('quota'); };
    assert.throws(() => transfer.importSnapshot(dest, next, text), /quota/);
    assert.equal(transfer.current(dest), text);
    dest.setItem = (key, value) => {
        Storage.prototype.setItem.call(dest, key, value);
        throw new Error('interrupted');
    };
    assert.throws(() => transfer.importSnapshot(dest, next, text), /interrupted/);
    assert.equal(transfer.importSnapshot(dest, next, text), false);
    assert.equal(transfer.current(dest), next);
    delete dest.setItem;
    assert.equal(transfer.rollback(dest, next), true);
    assert.equal(transfer.current(dest), text);
});

test('missing source, malformed, duplicate, foreign and future records fail before writing', () => {
    const {keys, text} = example();
    assert.throws(() => transfer.exportLegacy(new Storage(), keys));
    const dest = new Storage();
    transfer.importSnapshot(dest, text);
    const file = JSON.parse(text), entries = file.entries;
    for (const bad of [text.slice(0, -2), JSON.stringify({...file, version: 2}),
        ...[[], entries.concat(entries), [['app_library_books_key', '[]']],
            [['app_library_books_key', '{"id":{"id":"other"}}']],
            [['app_library_books_key', '{}'], ['app_library_item_data_a', '{']],
            [['app_library_books_key', '{}'], ['other', 'value']]].map(rows =>
            JSON.stringify({...file, entries: rows}))]) {
        assert.throws(() => transfer.importSnapshot(dest, bad, text));
    }
    assert.equal(transfer.current(dest), text);
    assert.equal(dest.writes, 1);
});
