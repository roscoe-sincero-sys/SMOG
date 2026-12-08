// SMOG site behaviour. Loaded on every signed-in page. No inline script anywhere (CSP script-src 'self').
(function () {
    'use strict';

    // ---- After an htmx swap, move focus to the new content's heading so keyboard and screen-reader users
    //      know something changed (WCAG 2.4.3 focus order, 4.1.3 status messages).
    document.body.addEventListener('htmx:afterSwap', function (e) {
        var target = e.detail.target;
        if (!target || target.id === 'search-suggestions') return;
        if (target.id === 'alerts-panel-body') {
            updateDatabaseNotifications(target);
            return;
        }
        var focusable = target.matches('[data-autofocus]') ? target : target.querySelector('[data-autofocus]');
        if (focusable) focusable.focus();
    });

    // Server errors that are not 2xx: show a message in the live region instead of failing silently.
    document.body.addEventListener('htmx:responseError', function (e) {
        if (e.detail.elt?.id === 'database-notification-read') return;
        if (e.detail.elt?.id === 'alerts-panel-body' && e.detail.xhr.status === 401) return;
        var flash = document.getElementById('flash');
        if (!flash) return;
        flash.innerHTML = '<div class="usa-alert usa-alert--error usa-alert--slim smog-flash" role="alert"><div class="usa-alert__body">' +
            '<p class="usa-alert__text"><strong>Something went wrong.</strong> The request could not be completed (status ' +
            Number(e.detail.xhr.status) + '). Try again.</p></div></div>';
    });

    // Validation summaries on full-page form posts: focus them so the errors are announced.
    var summary = document.querySelector('[data-autofocus-onload].validation-summary-errors');
    if (summary) summary.focus();

    // ---- Disclosure panels (notifications) -------------------------------------------------------------------
    document.querySelectorAll('[data-toggle-panel]').forEach(function (button) {
        var panel = document.getElementById(button.getAttribute('data-toggle-panel'));
        if (!panel) return;
        function close() { panel.hidden = true; button.setAttribute('aria-expanded', 'false'); }
        button.addEventListener('click', function () {
            var open = panel.hidden;
            panel.hidden = !open;
            button.setAttribute('aria-expanded', String(open));
        });
        document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && !panel.hidden) { close(); button.focus(); } });
        document.addEventListener('click', function (e) { if (!panel.hidden && !panel.contains(e.target) && !button.contains(e.target)) close(); });
    });

    var databaseNotificationStatus = document.getElementById('database-notification-status');
    var databaseNotificationIndicator = document.getElementById('database-notification-indicator');
    var databaseNotificationPanel = document.getElementById('alerts-panel');
    var databaseNotificationPreview = document.getElementById('alerts-panel-body');
    var databaseNotificationHistory = document.querySelector('[data-notification-history-read-through]');
    var databaseNotificationRead = document.getElementById('database-notification-read');
    var requestedReadThrough = 0n;

    function localizeNotificationTimes(container) {
        container.querySelectorAll('time[data-notification-local-time]').forEach(function (time) {
            var date = new Date(time.dateTime);
            if (Number.isNaN(date.getTime())) return;
            time.textContent = date.toLocaleString(undefined, {
                year: 'numeric', month: 'short', day: 'numeric', hour: 'numeric', minute: '2-digit', timeZoneName: 'short',
            });
        });
    }

    function updateDatabaseNotifications(preview) {
        localizeNotificationTimes(preview);
        var state = preview.querySelector('[data-database-warning], [data-database-changed]');
        if (state) {
            var showWarning = (state.dataset.databaseWarning ?? state.dataset.databaseChanged) === 'true';
            var message = showWarning ? 'Application and database maybe out of sync.' : '';
            databaseNotificationIndicator.hidden = !showWarning;
            if (databaseNotificationStatus.textContent !== message) databaseNotificationStatus.textContent = message;
        }
        acknowledgeVisibleNotifications();
    }

    function acknowledgeVisibleNotifications() {
        if (!databaseNotificationRead || document.hidden) return;
        var throughId = databaseNotificationHistory?.dataset.notificationHistoryReadThrough;
        if (!databaseNotificationPanel.hidden) {
            var preview = databaseNotificationPreview.querySelector('[data-notification-read-through]');
            throughId = preview?.dataset.notificationReadThrough || throughId;
        }
        if (!throughId || BigInt(throughId) <= requestedReadThrough) return;
        requestedReadThrough = BigInt(throughId);
        databaseNotificationRead.elements.throughId.value = throughId;
        htmx.trigger(databaseNotificationRead, 'notifications-viewed');
    }

    if (databaseNotificationRead) {
        document.getElementById('database-notification-toggle').addEventListener('click', acknowledgeVisibleNotifications);
        document.addEventListener('visibilitychange', acknowledgeVisibleNotifications);
        databaseNotificationRead.addEventListener('htmx:afterRequest', function (e) {
            if (e.detail.failed) requestedReadThrough = 0n;
        });
    }
    localizeNotificationTimes(document);

    document.querySelectorAll('[data-filter-options]').forEach(function (filter) {
        var select = document.getElementById(filter.dataset.filterOptions);
        if (!select) return;
        filter.addEventListener('input', function () {
            var search = filter.value.trim().toLowerCase();
            Array.from(select.options).forEach(function (option) {
                option.hidden = Boolean(option.value) && !option.text.toLowerCase().includes(search);
            });
            if (select.selectedOptions[0]?.hidden) select.value = '';
        });
    });

    var followUpSource = document.querySelector('[data-follow-up-source]');
    var followUpType = document.querySelector('.smog-follow-up #ApplicationTypeCode');
    if (followUpSource && followUpType) {
        function updateFollowUpTypes() {
            var allowChanges = followUpSource.selectedOptions[0]?.dataset.currentTerm === 'true';
            Array.from(followUpType.options).forEach(function (option) {
                option.disabled = option.value !== 'RENEWAL' && !allowChanges;
            });
            if (followUpType.selectedOptions[0]?.disabled) followUpType.value = 'RENEWAL';
        }
        followUpSource.addEventListener('change', updateFollowUpTypes);
        updateFollowUpTypes();
    }

    // ---- Search suggestions: Escape clears, arrow down moves into the list ------------------------------------
    var search = document.getElementById('global-search');
    var suggestions = document.getElementById('search-suggestions');
    if (search && suggestions) {
        search.addEventListener('keydown', function (e) {
            if (e.key === 'Escape') { suggestions.innerHTML = ''; }
            if (e.key === 'ArrowDown') {
                var first = suggestions.querySelector('a');
                if (first) { e.preventDefault(); first.focus(); }
            }
        });
        suggestions.addEventListener('keydown', function (e) {
            var links = Array.prototype.slice.call(suggestions.querySelectorAll('a'));
            var i = links.indexOf(document.activeElement);
            if (e.key === 'ArrowDown' && i < links.length - 1) { e.preventDefault(); links[i + 1].focus(); }
            if (e.key === 'ArrowUp') { e.preventDefault(); (i > 0 ? links[i - 1] : search).focus(); }
            if (e.key === 'Escape') { suggestions.innerHTML = ''; search.focus(); }
        });
        document.addEventListener('click', function (e) {
            if (!suggestions.contains(e.target) && e.target !== search) suggestions.innerHTML = '';
        });
    }

    // ---- Session timeout warning (WCAG 2.2.1 timing adjustable) ------------------------------------------------
    var opener = document.getElementById('session-timeout-opener');
    if (opener && opener.dataset.remainingMs && Number(opener.dataset.warningMs) > 0) {
        var warningMs = Number(opener.dataset.warningMs);
        var deadline = Date.now() + Number(opener.dataset.remainingMs);
        var remainingHeader = 'X-Smog-Session-Remaining-Ms';
        var timer, previousFocus;
        var warningOpen = false;
        var requestPending = false;
        var redirecting = false;
        var countdown = document.getElementById('session-countdown');
        var extend = document.getElementById('session-extend');
        var extendError = document.getElementById('session-extend-error');
        var logoutForm = document.getElementById('sign-out-form');
        var token = logoutForm.elements.__RequestVerificationToken.value;

        function renderCountdown() {
            var seconds = Math.max(0, Math.ceil((deadline - Date.now()) / 1000));
            countdown.textContent = Math.floor(seconds / 60) + ':' + String(seconds % 60).padStart(2, '0');
        }

        function showWarning() {
            if (warningOpen) return;
            document.querySelector('dialog[open]')?.close();
            previousFocus = document.activeElement;
            renderCountdown();
            // USWDS displays one modal at a time. Close any other modal before opening the warning.
            if (document.body.classList.contains('usa-js-modal--active')) opener.click();
            opener.click();
            warningOpen = true;
        }

        function setRemaining(value) {
            if (!value || !Number.isFinite(Number(value))) return false;
            var remaining = Number(value);
            deadline = Date.now() + remaining;
            if (warningOpen && remaining > warningMs) {
                document.getElementById('session-timeout-close').click();
                warningOpen = false;
                extendError.hidden = true;
                if (previousFocus && previousFocus.isConnected) previousFocus.focus();
            }
            return true;
        }

        function goToSignIn(response) {
            redirecting = true;
            clearTimeout(timer);
            window.location.replace(response.headers.get('Location') || '/Account/Login');
        }

        async function checkSession(warningDue) {
            requestPending = true;
            var retryMs = 3000;
            try {
                var response = await fetch(warningDue ? '/Account/SessionWarning' : '/Account/SessionStatus', {
                    method: warningDue ? 'POST' : 'GET',
                    headers: warningDue ? { 'RequestVerificationToken': token } : {},
                    cache: 'no-store'
                });
                if (response.status === 401) goToSignIn(response);
                else if (response.ok && setRemaining(response.headers.get(remainingHeader))) {
                    if (warningDue && response.status === 204 && deadline > Date.now()) showWarning();
                    retryMs = 0;
                }
            } catch (error) {
                // Retry the check after a temporary connection failure.
            } finally {
                requestPending = false;
                clearTimeout(timer);
                if (!redirecting) timer = setTimeout(tick, retryMs);
            }
        }

        function tick() {
            clearTimeout(timer);
            if (redirecting) return;
            var remaining = deadline - Date.now();
            if (warningOpen) renderCountdown();
            if (requestPending) timer = setTimeout(tick, 1000);
            // Another tab may have extended the cookie. Ask the server before leaving the page.
            else if (remaining <= 0) checkSession(false);
            else if (!warningOpen && remaining <= warningMs) checkSession(true);
            else timer = setTimeout(tick, warningOpen ? Math.min(remaining, 1000) : remaining - warningMs);
        }

        extend.addEventListener('click', async function () {
            if (requestPending || redirecting) return;
            requestPending = true;
            extend.setAttribute('aria-disabled', 'true');
            extendError.hidden = true;
            try {
                var response = await fetch('/Account/KeepAlive', {
                    method: 'POST', headers: { 'RequestVerificationToken': token }
                });
                if (response.status === 401) goToSignIn(response);
                else if (response.status !== 204 || !setRemaining(response.headers.get(remainingHeader))) extendError.hidden = false;
            } catch (error) {
                extendError.hidden = false;
            } finally {
                extend.removeAttribute('aria-disabled');
                requestPending = false;
                tick();
            }
        });
        document.getElementById('session-end').addEventListener('click', function () { logoutForm.requestSubmit(); });
        document.body.addEventListener('htmx:afterRequest', function (e) {
            if (setRemaining(e.detail.xhr.getResponseHeader(remainingHeader))) tick();
        });
        document.addEventListener('visibilitychange', function () { if (!document.hidden) tick(); });
        tick();
    }

    // ---- Side menu: scroll position, collapse and expand ----------------------------------------------------------
    var nav = document.getElementById('smog-primary-nav');
    var navScrollKey = 'smog.nav.scrollTop';

    function saveNavPosition() {
        if (!nav || !nav.clientHeight) return;
        try {
            window.sessionStorage.setItem(navScrollKey, String(nav.scrollTop));
        } catch (_) { /* Navigation still works if browser storage is unavailable. */ }
    }

    function restoreNavPosition() {
        if (!nav || !nav.clientHeight) return;
        try {
            var position = parseFloat(window.sessionStorage.getItem(navScrollKey));
            if (Number.isFinite(position)) nav.scrollTop = position;
        } catch (_) { /* Navigation still works if browser storage is unavailable. */ }
    }

    // Desktop remembers the display preference. On small screens the menu opens on demand so content comes first.
    var navToggle = document.getElementById('smog-nav-toggle');
    var shell = document.getElementById('smog-shell');
    if (navToggle && shell) {
        var navLabel = navToggle.querySelector('.smog-nav-toggle__label');
        var navIcon = navToggle.querySelector('use');
        var mobileMenu = window.matchMedia('(max-width: 63.99em)');
        var desktopCollapsed = shell.classList.contains('smog-shell--collapsed');
        function setMenuCollapsed(collapsed) {
            shell.classList.toggle('smog-shell--collapsed', collapsed);
            navToggle.setAttribute('aria-expanded', collapsed ? 'false' : 'true');
            if (navLabel) navLabel.textContent = collapsed ? 'Expand menu' : 'Collapse menu';
            if (navIcon) navIcon.setAttribute('href', '/lib/uswds/img/sprite.svg#' + (collapsed ? 'navigate_next' : 'navigate_before'));
        }
        function applyMenuPreference() { setMenuCollapsed(mobileMenu.matches || desktopCollapsed); }
        applyMenuPreference();
        mobileMenu.addEventListener('change', applyMenuPreference);
        navToggle.addEventListener('click', function () {
            var collapsed = !shell.classList.contains('smog-shell--collapsed');
            if (mobileMenu.matches && collapsed) saveNavPosition();
            setMenuCollapsed(collapsed);
            if (mobileMenu.matches) {
                if (!collapsed) restoreNavPosition();
                return;
            }
            desktopCollapsed = collapsed;
            document.cookie = 'smog.nav=' + (collapsed ? 'collapsed' : 'expanded') + '; path=/; max-age=31536000; samesite=strict' +
                (location.protocol === 'https:' ? '; secure' : '');
        });
    }

    // ---- Side menu: description pop-ups ---------------------------------------------------------------------------
    // Escape hides a pop-up that hover or focus opened (WCAG 1.4.13 dismissible); moving to another item shows it again.
    if (nav) {
        restoreNavPosition();
        window.addEventListener('pagehide', saveNavPosition);
        window.addEventListener('pageshow', function (event) {
            if (event.persisted) restoreNavPosition();
        });

        var sidebar = nav.closest('.smog-sidebar');
        function positionNavTips() {
            var navBounds = nav.getBoundingClientRect();
            var sidebarEdge = sidebar.getBoundingClientRect().right;
            // Fixed positioning puts the descriptions outside the scrolling area. Follow each visible link as it scrolls.
            nav.querySelectorAll('.smog-nav__item:hover, .smog-nav__item:focus-within').forEach(function (item) {
                var tip = item.querySelector('.smog-nav__tip');
                var itemBounds = item.getBoundingClientRect();
                var top = Math.max(navBounds.top, itemBounds.top);
                var bottom = Math.min(navBounds.bottom, itemBounds.bottom);
                tip.style.visibility = bottom > top ? '' : 'hidden';
                tip.style.top = ((top + bottom) / 2) + 'px';
                tip.style.left = sidebarEdge + 'px';
                tip.style.setProperty('--smog-tip-gap', Math.max(0, sidebarEdge - itemBounds.right) + 'px');
            });
        }

        document.addEventListener('keydown', function (e) { if (e.key === 'Escape') nav.classList.add('smog-nav--tips-hidden'); });
        nav.addEventListener('focusin', function () {
            nav.classList.remove('smog-nav--tips-hidden');
            positionNavTips();
        });
        nav.addEventListener('mouseover', function (e) {
            var item = e.target.closest && e.target.closest('.smog-nav__item');
            if (item && item !== nav.lastTipItem) { nav.lastTipItem = item; nav.classList.remove('smog-nav--tips-hidden'); }
            positionNavTips();
        });
        nav.addEventListener('scroll', positionNavTips);
        window.addEventListener('scroll', positionNavTips);
        window.addEventListener('resize', positionNavTips);
    }

    // ---- Role matrix legend ----------------------------------------------------------------------------------------
    var roleLegend = document.getElementById('role-action-legend');
    if (roleLegend && typeof roleLegend.showPopover === 'function') {
        var legendWrapper = roleLegend.parentElement;
        var legendButton = legendWrapper.querySelector('button');
        var openedOnHover = false;

        function positionRoleLegend() {
            if (!roleLegend.matches(':popover-open')) return;
            var anchor = legendButton.getBoundingClientRect();
            var panel = roleLegend.getBoundingClientRect();
            var viewportWidth = document.documentElement.clientWidth;
            var left = Math.max(8, Math.min(anchor.left, viewportWidth - panel.width - 8));
            var top = anchor.bottom + panel.height + 8 <= window.innerHeight
                ? anchor.bottom : Math.max(8, anchor.top - panel.height);
            roleLegend.style.margin = '0';
            roleLegend.style.inset = 'auto';
            roleLegend.style.left = left + 'px';
            roleLegend.style.top = top + 'px';
        }

        // Native click, keyboard and touch activation remain available alongside hover.
        legendWrapper.addEventListener('pointerenter', function (event) {
            if (event.pointerType === 'touch' || roleLegend.matches(':popover-open')) return;
            openedOnHover = true;
            roleLegend.showPopover();
            positionRoleLegend();
        });
        legendWrapper.addEventListener('pointerleave', function () {
            if (openedOnHover && roleLegend.matches(':popover-open')) roleLegend.hidePopover();
            openedOnHover = false;
        });
        roleLegend.addEventListener('toggle', positionRoleLegend);
        window.addEventListener('scroll', positionRoleLegend, { capture: true, passive: true });
        window.addEventListener('resize', positionRoleLegend);
    }
})();
