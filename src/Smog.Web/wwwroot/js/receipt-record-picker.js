// Each receipt picker requests one page of matches and posts only the selected record ID.
customElements.define('smog-receipt-picker', class extends HTMLElement {
    connectedCallback() {
        if (this.cancelSearch) return;

        const kind = this.dataset.kind;
        const dialog = this.querySelector('dialog');
        const opener = this.querySelector('[data-open-picker]');
        const remove = this.querySelector('[data-remove-picker]');
        const selectedId = this.querySelector('[data-selected-id]');
        const selection = this.querySelector('[data-selection]');
        const search = this.querySelector('[data-search]');
        const status = this.querySelector('[data-search-status]');
        const results = this.querySelector('[data-results]');
        const pagination = this.querySelector('[data-pagination]');
        const previous = this.querySelector('[data-previous]');
        const next = this.querySelector('[data-next]');
        let timer;
        let request;
        let currentPage = 1;

        this.cancelSearch = () => {
            clearTimeout(timer);
            request?.abort();
            request = null;
        };

        function showStatus(message) {
            results.replaceChildren();
            results.hidden = true;
            pagination.hidden = true;
            status.textContent = message;
        }

        function selectRecord(id, label) {
            selectedId.value = id ?? '';
            selection.textContent = label ?? `No ${kind} selected.`;
            opener.textContent = `${id == null ? 'Find' : 'Change'} ${kind}`;
            remove.hidden = id == null;
        }

        const load = async (page, focusResults = false) => {
            this.cancelSearch();
            const query = search.value.trim();
            if (query.length < 2) {
                showStatus('');
                return;
            }

            const pending = new AbortController();
            request = pending;
            const url = new URL(this.dataset.endpoint, location.origin);
            url.searchParams.set('q', query);
            url.searchParams.set('page', page);
            showStatus('Searching…');

            try {
                const response = await fetch(url, { signal: pending.signal, cache: 'no-store' });
                if (pending.signal.aborted || !dialog.open) return;
                if (response.status === 429) {
                    showStatus('Too many searches. Wait a moment and press Enter to try again.');
                    if (focusResults) search.focus();
                    return;
                }
                if (!response.ok) throw new Error('Search failed');
                const data = await response.json();
                if (pending.signal.aborted || !dialog.open) return;

                if (!data.items.length) {
                    showStatus(`No matching ${kind}s. Try a different search.`);
                    if (focusResults) search.focus();
                    return;
                }

                currentPage = data.pageNumber;
                const offset = (currentPage - 1) * data.pageSize;
                status.textContent = `Showing ${offset + 1}–${offset + data.items.length} of ${data.totalCount} matches.`;
                for (const match of data.items) {
                    const item = document.createElement('li');
                    const button = document.createElement('button');
                    button.type = 'button';
                    button.className = 'usa-button usa-button--outline smog-record-dialog__match';
                    button.textContent = match.label;
                    button.addEventListener('click', () => {
                        dialog.close();
                        selectRecord(match.id, match.label);
                    });
                    item.append(button);
                    results.append(item);
                }
                results.hidden = false;
                previous.disabled = currentPage === 1;
                next.disabled = offset + data.items.length >= data.totalCount;
                pagination.hidden = previous.disabled && next.disabled;
                if (focusResults) results.querySelector('button').focus();
            } catch {
                if (pending.signal.aborted) return;
                showStatus(`Could not load ${kind}s. Press Enter to try again.`);
                if (focusResults) search.focus();
            } finally {
                if (request === pending) request = null;
            }
        };

        opener.addEventListener('click', () => {
            search.value = '';
            showStatus('');
            opener.focus();
            dialog.showModal();
            search.focus();
        });
        remove.addEventListener('click', () => {
            selectRecord(null, null);
            opener.focus();
        });
        this.querySelector('[data-cancel]').addEventListener('click', () => dialog.close());
        dialog.addEventListener('close', this.cancelSearch);
        search.addEventListener('input', () => {
            this.cancelSearch();
            showStatus('');
            if (search.value.trim().length >= 2) timer = setTimeout(() => load(1), 250);
        });
        search.addEventListener('keydown', event => {
            if (event.key === 'Enter' && !event.isComposing) {
                event.preventDefault();
                load(1);
            }
            if (event.key === 'ArrowDown' && !results.hidden) {
                event.preventDefault();
                results.querySelector('button').focus();
            }
        });
        previous.addEventListener('click', () => load(currentPage - 1, true));
        next.addEventListener('click', () => load(currentPage + 1, true));
    }

    disconnectedCallback() {
        this.cancelSearch?.();
    }
});
