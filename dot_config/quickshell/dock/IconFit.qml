import QtQuick
import "DockModel.js" as DockModel

// Measures each icon's visible artwork once per URL, so the dock can size
// icons by what they draw rather than by their canvas (DockModel.fitScale).
// A Canvas because it is the one QML item that hands back pixels; it never
// paints anything on screen.
Canvas {
    id: root

    // Big enough that a one-pixel error is ~1%, small enough to scan quickly.
    readonly property int samplePixels: 96
    // url -> artwork bounds (DockModel.iconBounds; null when unmeasurable),
    // replaced rather than mutated so bindings reading it update.
    property var bounds: ({})
    property var pending: []

    width: samplePixels
    height: samplePixels
    visible: false
    renderTarget: Canvas.Image
    renderStrategy: Canvas.Immediate

    function boundsFor(url: string): var {
        return Object.prototype.hasOwnProperty.call(root.bounds, url) ? root.bounds[url] : null;
    }

    // 1 until `url` has been measured.
    function scaleFor(url: string): real {
        return DockModel.fitScale(root.boundsFor(url));
    }

    // { x, y } in whole pixels, for the icon drawn `drawnPixels` wide.
    function offsetFor(url: string, drawnPixels: real): var {
        return DockModel.fitOffset(root.boundsFor(url), drawnPixels);
    }

    function measure(url: string): void {
        if (!url || Object.prototype.hasOwnProperty.call(root.bounds, url) || root.pending.indexOf(url) >= 0)
            return;
        root.pending = root.pending.concat([url]);
        root.loadImage(url, Qt.size(root.samplePixels, root.samplePixels));
        root.drain();
    }

    function drain(): void {
        if (!root.available)
            return;
        const done = root.pending.filter(url => root.isImageLoaded(url) || root.isImageError(url));
        if (done.length === 0)
            return;
        const ctx = root.getContext("2d");
        const next = Object.assign({}, root.bounds);
        for (const url of done) {
            let measured = null;
            if (root.isImageLoaded(url)) {
                ctx.clearRect(0, 0, root.samplePixels, root.samplePixels);
                ctx.drawImage(url, 0, 0, root.samplePixels, root.samplePixels);
                measured = DockModel.iconBounds(ctx.getImageData(0, 0, root.samplePixels, root.samplePixels));
            }
            root.unloadImage(url);
            next[url] = measured;
        }
        root.pending = root.pending.filter(url => done.indexOf(url) < 0);
        root.bounds = next;
    }

    onImageLoaded: root.drain()
    onAvailableChanged: root.drain()
}
