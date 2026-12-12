/* Offline A1 transfer adapter. Keep ES5 syntax for the old-origin exporter. */
(function (root, factory) {
    if (typeof module === 'object' && module.exports) {
        module.exports = factory();
    } else {
        root.MinstrelMigration = factory();
    }
}(this, function () {
    'use strict';
    var library = 'app_library_books_key';
    var prefix = 'app_library_item_data_';
    var slot = 'minstrel.legacy.v1';
    var format = 'it.readbeyond.minstrel.localStorage';
    var owns = Object.prototype.hasOwnProperty;

    function requireValid(condition) {
        if (!condition) { throw new Error('Invalid Minstrel migration data'); }
    }

    function parse(text) {
        requireValid(typeof text === 'string');
        try { return JSON.parse(text); }
        catch (error) { throw new Error('Malformed migration JSON'); }
    }

    function dictionary(value) {
        requireValid(value !== null && typeof value === 'object' && !Array.isArray(value));
        return value;
    }

    // Values stay raw strings in the transfer file. Parse copies for inspection only.
    function inspect(text) {
        var file = dictionary(parse(text));
        requireValid(file.format === format && file.version === 1 && Array.isArray(file.entries));
        var settings = Object.create(null);
        var items = Object.create(null);
        var books;
        var last = '';
        file.entries.forEach(function (pair) {
            requireValid(Array.isArray(pair) && pair.length === 2);
            var key = pair[0], raw = pair[1];
            requireValid(typeof key === 'string' && key > last && typeof raw === 'string');
            last = key; // Strictly ordered unique keys, including orphan item records.
            if (key === library) {
                books = dictionary(parse(raw));
                Object.keys(books).forEach(function (id) {
                    var book = dictionary(books[id]);
                    requireValid(id && (!owns.call(book, 'id') || book.id === id));
                });
            } else if (key.indexOf(prefix) === 0) {
                var id = key.slice(prefix.length);
                requireValid(id.length > 0);
                items[id] = dictionary(parse(raw));
            } else {
                requireValid(/^app_[a-z0-9_]+_key$/.test(key));
                settings[key] = raw;
            }
        });
        requireValid(books !== undefined);
        return {books: books, items: items, settings: settings};
    }

    function exportLegacy(source, keys) {
        // Use the source version's RB.Storage.Keys, not all data sharing its origin.
        requireValid(keys && keys.LIBRARY_BOOKS === library);
        var allowed = Object.create(null);
        Object.keys(keys).forEach(function (name) { allowed[keys[name]] = true; });
        var names = [];
        for (var i = 0; i < source.length; i++) {
            var key = source.key(i);
            if (allowed[key] || key.indexOf(prefix) === 0) { names.push(key); }
        }
        var entries = names.sort().map(function (name) { return [name, source.getItem(name)]; });
        var text = JSON.stringify({format: format, version: 1, entries: entries});
        inspect(text);
        return text;
    }

    // One atomic Web Storage write publishes the new snapshot and its undo record.
    // These are inert transfer data, never assigned to live reader settings or file APIs.
    function state(target) {
        var raw = target.getItem(slot);
        if (raw === null) { return {active: null, previous: null}; }
        var saved = dictionary(parse(raw));
        inspect(saved.active);
        if (saved.previous !== null) { inspect(saved.previous); }
        return saved;
    }

    function current(target) {
        return state(target).active;
    }

    function importSnapshot(target, text, expectedCurrent) {
        inspect(text);
        var old = current(target);
        if (old === text) { return false; }
        if (old !== (expectedCurrent === undefined ? null : expectedCurrent)) {
            throw new Error('Existing migration changed. Review before replacement.');
        }
        target.setItem(slot, JSON.stringify({active: text, previous: old}));
        return true;
    }

    function rollback(target, expectedCurrent) {
        var saved = state(target);
        if (saved.active === null || saved.active !== expectedCurrent) { return false; }
        if (saved.previous === null) {
            target.removeItem(slot);
        } else {
            target.setItem(slot, JSON.stringify({active: saved.previous, previous: null}));
        }
        return true;
    }

    return {exportLegacy: exportLegacy, inspect: inspect, importSnapshot: importSnapshot,
            current: current, rollback: rollback};
}));
