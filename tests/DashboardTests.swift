import Foundation
import JavaScriptCore

// Run the same tree projection as the live dashboard, without a web server or browser.
let html = try String(contentsOfFile: "index.html", encoding: .utf8)
let start = html.range(of: #"<script id="thread-tree">"#)!.upperBound
let end = html[start...].range(of: "</script>")!.lowerBound
let context = JSContext()!
context.exceptionHandler = { _, exception in fatalError(exception!.toString()) }
context.evaluateScript(String(html[start..<end]))
context.evaluateScript("""
    function check(value, reason) { if (!value) throw Error(reason); }
    const main = {id: 'm', title: 'Editor'};
    const parent = {id: 'p', title: 'Search', parent: 'm', group: 'Editor', state: 'running'};
    const contextOnly = {id: 'c', title: 'Rendering'};
    const leaf = {id: 'l', title: 'Search', parent: 'c', group: 'Rendering',
                  ancestors: [main, parent, contextOnly], state: 'running', unread: true};
    const other = {id: 's', title: 'Sidebar', parent: 'm', group: 'Editor', state: 'idle'};
    const threads = [leaf, other, parent, leaf];
    const {rows, running} = projectThreads(threads, new Set());
    check(rows.map(item => item.id).join('') === 'mpcls', 'Stable tree order with child before parent');
    check(running === 2 && rows[0].below === 3, 'Only watched IDs contribute to counts, once each');
    check(rows[1].runningBelow === 1 && rows[1].thread.state === 'running', 'Independent timers and counts');
    check(rows[1].guides.join() === 'tee' && rows[4].guides.join() === 'elbow',
          'The main branch continues to the final sibling and stops there');
    check(rows[2].guides.join() === 'stem,elbow' && rows[3].guides.join() === 'stem,gap,elbow',
          'Keep outer lines through grandchildren, with no stray lines under a last child');
    check(!rows[2].thread && rows[3].depth === 3, 'Unwatched ancestors supply context');
    check(!rows[1].unread && rows[3].unread, 'Only own dots on expanded rows');
    const folded = projectThreads(threads, new Set(['p'])).rows;
    check(folded[1].guides.join() === 'tee' && folded[4].guides.join() === 'elbow',
          'Collapsing a branch preserves the connection to its next sibling');
    check(folded[1].unread && folded[2].hidden && folded[3].hidden && !folded[4].hidden,
          'Branch collapse propagates the dot and leaves siblings visible');
    const root = projectThreads(threads, new Set(['m', 'p'])).rows[0];
    check(root.runningBelow === 2 && root.unread, 'Folding the main thread keeps live totals');
    const next = projectThreads([{...leaf, state: 'idle', unread: false}, parent], new Set(['m']));
    check(next.running === 1 && !next.rows[0].unread, 'Folded updates remove stale states');
    const deepPath = Array.from({length: 120}, (_, i) => ({id: String(i), title: 'Level ' + i}));
    const deep = projectThreads([{...leaf, ancestors: deepPath, parent: '119'}], new Set(['50']));
    check(deep.rows[120].guides.length === 4, 'Indentation stays bounded for deep branches');
    check(deep.rows[120].depth === 120 && deep.rows[50].unread && deep.rows[0].below === 1,
          'Deep paths retain context and never multiply the single watched chat');
    const capped = projectThreads([
      {...leaf, parent: '4', ancestors: deepPath.slice(0, 5)},
      {...other, parent: '3', ancestors: deepPath.slice(0, 4)}
    ], new Set()).rows;
    check(capped[5].guides[3] === 'tee' && capped[6].guides[3] === 'elbow',
          'The shared rail continues past a deeply nested leaf until the final sibling');
    """)
print("Dashboard hierarchy, folding, distinct counts and unread indicators passed")

// Exercise the same font sync on initial load, a settings update and reset.
let appearance = html.components(separatedBy: "<script>")[1].components(separatedBy: "</script>")[0]
context.evaluateScript("""
    const style = {setProperty(key, value) { this[key] = value; }};
    const document = {documentElement: {dataset: {}, style, removeAttribute() {}}};
    """)
context.evaluateScript(appearance)
context.evaluateScript("""
    const palette = {surface:'#063121', ink:'#c7e6da', accent:'#e4f222', uiSize:14, codeSize:12};
    syncAppearance({...palette, textZoom: 120});
    check(parseFloat(style.fontSize) === 16.8 && Math.abs(parseFloat(style['--code-size']) - 14.4) < 1e-6,
          'Text and timers zoom together');
    syncAppearance(palette);
    check(style.fontSize === '14px' && style['--code-size'] === '12px', 'Restore original sizes');
    """)
print("Dashboard text zoom and reset passed")
