// GIS site map on the Reports page. Data comes from the map element's data-map attribute (JSON, HTML-encoded by Razor); the same sites are listed in
// an accessible table beneath the map, so the map is an enhancement rather than the only way to get the information.
(function () {
    'use strict';
    var el = document.getElementById('site-map');
    if (!el || !el.hasAttribute('data-map') || typeof L === 'undefined') return;

    var data = JSON.parse(el.getAttribute('data-map'));
    var map = L.map(el, { scrollWheelZoom: false, keyboard: true, zoomControl: false }).setView([39.0458, -76.6413], 8);
    L.tileLayer(data.tileUrl, { attribution: data.attribution, maxZoom: 18 }).addTo(map);

    function text(tag, value, cls) {
        var node = document.createElement(tag);
        node.textContent = value;
        if (cls) node.className = cls;
        return node;
    }

    var zoom = L.control({ position: 'topleft' });
    zoom.onAdd = function () {
        var controls = L.DomUtil.create('div', 'smog-map__zoom');
        L.DomEvent.disableClickPropagation(controls);
        var zoomIn = text('button', 'Zoom in', 'usa-button usa-button--outline');
        var zoomOut = text('button', 'Zoom out', 'usa-button usa-button--outline');
        zoomIn.type = zoomOut.type = 'button';
        zoomIn.addEventListener('click', function (e) { map.zoomIn(map.options.zoomDelta * (e.shiftKey ? 3 : 1)); });
        zoomOut.addEventListener('click', function (e) { map.zoomOut(map.options.zoomDelta * (e.shiftKey ? 3 : 1)); });
        function updateZoomButtons() {
            zoomIn.disabled = map.getZoom() >= map.getMaxZoom();
            zoomOut.disabled = map.getZoom() <= map.getMinZoom();
        }
        controls.append(zoomIn, zoomOut);
        map.on('zoomend zoomlevelschange', updateZoomButtons);
        updateZoomButtons();
        return controls;
    };
    zoom.addTo(map);

    var bounds = [];
    data.sites.forEach(function (s) {
        var popup = document.createElement('div');
        var link = text('a', s.name);
        link.href = '/Permits/Details/' + encodeURIComponent(s.permitId);
        var title = document.createElement('strong');
        title.appendChild(link);
        popup.appendChild(title);
        popup.appendChild(document.createElement('br'));
        popup.appendChild(text('span', s.number + ' · ' + s.type + ' · ' + s.county));
        popup.appendChild(document.createElement('br'));
        popup.appendChild(text('span', s.status, 'usa-tag smog-status'));
        var close = text('button', 'Close site details', 'usa-button usa-button--unstyled smog-map__close');
        close.type = 'button';
        popup.appendChild(close);

        // Marker title gives keyboard and screen-reader users a name for each focusable marker.
        var marker = L.marker([s.lat, s.lng], { title: s.name + ' (' + s.number + ')', alt: s.name, keyboard: true })
            .addTo(map).bindPopup(popup, { closeButton: false });
        close.addEventListener('click', function () {
            marker.closePopup();
            marker.getElement()?.focus();
        });
        bounds.push([s.lat, s.lng]);
    });
    if (bounds.length === 1) map.setView(bounds[0], 10);
    else if (bounds.length > 1) map.fitBounds(bounds, { padding: [40, 40], maxZoom: 10 });
})();
