"use strict";

const $ = id => document.getElementById(id);
const labels = {
    STORE_NAME: "매장명", NAME: "재료명", CURRENT_QUANTITY: "현재 재고",
    SALES_DATE: "판매일", RECIPE_NAME: "메뉴명", SOLD_QUANTITY: "판매량",
    SALES_AMOUNT: "판매금액", USAGE_COUNT: "사용 횟수", TOTAL_USAGE: "총사용량",
    BASE_UNIT: "기준 단위", WASTE_QUANTITY: "폐기량", PROVIDER_NAME: "공급자명",
    MIN_PRICE: "최저 단가", MAX_PRICE: "최고 단가", AVG_PRICE: "평균 단가",
    LAST_PRICE: "최근 입고 단가", PRICE: "판매가", INGRE_PRICE: "재료비",
    MARGIN_RATE: "마진율(%)", CURRENT_QTY: "현재 재고", PREORDER_POINT: "재주문 기준",
    DAILY_QTY: "일평균 출고량", EXPECTED_REORDER_DATE: "예상 재주문일",
    TOTAL_SALES: "총매출", MAX_DAILY_SALES: "하루 최고 매출",
    INGRE_ID: "재료 ID", TYPE: "재료 유형", STORE_ID: "매장 ID",
    PHONE: "전화번호", ZIP_CODE: "우편번호", DETAILED_ADDR: "상세 주소",
    PROVIDER_ID: "공급자 ID", BATCH_ID: "배치 ID", UNIT_PRICE: "매입단가",
    EXP_DATE: "유통기한", RECEIVED_AT: "입고일시", RECEIVED_QUANTITY: "입고량",
    OUT_ID: "출고 ID", OCCURRED_AT: "출고일시", OUT_TYPE: "출고 유형",
    QUANTITY: "출고량", AMOUNT_PER_PORTION: "1인분 사용량",
    SALES_ID: "판매 ID", SALE_UNIT_PRICE: "판매단가"
};
const fieldInfo = {
    store_name: ["매장명", "stores"],
    ingredient_name: ["재료명", "ingredients"],
    ingredient_name1: ["첫 번째 재료", "ingredients"],
    ingredient_name2: ["두 번째 재료", "ingredients"],
    ingredient_type: ["재료 유형", "types"],
    start_date: ["조회 시작일", "date"],
    end_date: ["조회 종료일", "date"]
};
const state = {
    options: null, mode: "query", source: "1", page: 0,
    columns: [], rows: [], selected: -1, total: 0, pageSize: 50,
    editing: null, requestId: 0, loading: false, saving: false
};

function label(name) { return labels[name.toUpperCase()] || name; }
function setStatus(text, kind = "") {
    $("status").textContent = text;
    $("status").className = kind;
}

async function api(url, options = {}) {
    const response = await fetch(url, options);
    const data = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(data.error || "요청에 실패했습니다. 잠시 후 다시 시도하세요.");
    return data;
}

function updateActions() {
    const table = state.mode === "table";
    $("record-actions").hidden = !table;
    $("insert-button").disabled = state.loading || state.saving || !state.columns.length;
    const disabled = state.selected < 0 || state.loading || state.saving;
    $("update-button").disabled = disabled;
    $("delete-button").disabled = disabled;
    $("search-button").disabled = !state.options || state.loading || state.saving;
    $("search-button").textContent = state.loading ? "조회 중…" : "조회";
    $("mode").disabled = state.saving;
    $("source").disabled = !state.options || state.saving;
    $("prev-button").disabled = state.loading || state.saving || state.page === 0;
    $("next-button").disabled = state.loading || state.saving || (state.page + 1) * state.pageSize >= state.total;
}

function hideEditor() {
    $("editor").hidden = true;
    state.editing = null;
    $("editor-error").hidden = true;
}

function empty(message = "조회 조건을 선택하면 여기에 결과가 표시됩니다.") {
    $("result-head").replaceChildren();
    $("result-body").replaceChildren();
    const tr = document.createElement("tr");
    const td = document.createElement("td");
    td.className = "empty";
    td.textContent = message;
    tr.append(td);
    $("result-body").append(tr);
    $("result-count").textContent = "0건";
}

function selectRow(index) {
    state.selected = index;
    document.querySelectorAll("#result-body tr[data-selectable]").forEach((row, i) => {
        row.classList.toggle("selected", i === index);
        row.querySelector("input").checked = i === index;
    });
    $("selection-hint").textContent = `${state.page * state.pageSize + index + 1}번째 행 선택됨 · 수정 또는 삭제할 수 있습니다.`;
    hideEditor();
    updateActions();
}

function renderTable() {
    const isTable = state.mode === "table";
    const names = state.columns.map(c => typeof c === "string" ? c : c.name);
    const head = document.createElement("tr");
    const first = document.createElement("th");
    first.textContent = isTable ? "선택" : "No";
    first.className = isTable ? "select-cell" : "row-number";
    head.append(first);
    names.forEach(name => {
        const th = document.createElement("th");
        th.scope = "col";
        th.textContent = label(name);
        th.title = name;
        head.append(th);
    });
    $("result-head").replaceChildren(head);
    const body = document.createDocumentFragment();
    state.rows.forEach((record, index) => {
        const tr = document.createElement("tr");
        const td = document.createElement("td");
        td.className = isTable ? "select-cell" : "row-number";
        if (isTable) {
            const radio = document.createElement("input");
            radio.type = "radio";
            radio.name = "selected-row";
            radio.setAttribute("aria-label", `${state.page * state.pageSize + index + 1}번째 행 선택`);
            radio.addEventListener("change", () => selectRow(index));
            td.append(radio);
            tr.dataset.selectable = "true";
            tr.addEventListener("click", event => {
                if (event.target !== radio && !state.saving) selectRow(index);
            });
            tr.addEventListener("dblclick", () => {
                if (!state.saving) { selectRow(index); showEditor("update"); }
            });
        } else td.textContent = index + 1;
        tr.append(td);
        names.forEach((name, columnIndex) => {
            const cell = document.createElement("td");
            const value = isTable ? record.values[name] : record[columnIndex];
            if (value === null) {
                cell.textContent = "NULL";
                cell.className = "null";
                cell.title = "값 없음 또는 계산 불가";
            } else if (typeof value === "number") {
                cell.textContent = new Intl.NumberFormat("ko-KR", { maximumFractionDigits: 4 }).format(value);
                cell.className = "number";
                cell.title = String(value);
            } else cell.textContent = value;
            tr.append(cell);
        });
        body.append(tr);
    });
    if (!state.rows.length) {
        const tr = document.createElement("tr");
        const td = document.createElement("td");
        td.colSpan = names.length + 1;
        td.className = "empty";
        td.textContent = isTable ? "등록된 레코드가 없습니다. ‘레코드 추가’로 새 레코드를 등록하세요." : "조건에 맞는 결과가 없습니다. 조회 조건과 기간을 확인하세요.";
        tr.append(td);
        body.append(tr);
    }
    $("result-body").replaceChildren(body);
    $("result-count").textContent = `${state.total.toLocaleString("ko-KR")}건`;
    $("pagination").hidden = !isTable;
    $("page-label").textContent = `${state.page + 1} / ${Math.max(1, Math.ceil(state.total / state.pageSize))} 페이지`;
    $("selection-hint").textContent = "행을 선택하면 수정·삭제할 수 있습니다. 두 번 클릭하면 수정합니다.";
    $("table-caption").textContent = $("result-title").textContent;
    updateActions();
}

function buildFields() {
    $("extra-filters").replaceChildren();
    if (state.mode === "table") return;
    const config = state.options.features.find(f => String(f.id) === state.source);
    config.fields.forEach(name => {
        const [title, source] = fieldInfo[name];
        const wrapper = document.createElement("div");
        wrapper.className = "filter";
        const text = document.createElement("label");
        text.htmlFor = `filter-${name}`;
        text.textContent = title;
        let input;
        if (source === "date") {
            input = document.createElement("input");
            input.type = "date";
            input.value = state.options.default_date;
        } else {
            input = document.createElement("select");
            input.add(new Option(`${title} 선택`, ""));
            state.options[source].forEach(value => input.add(new Option(value, value)));
        }
        input.id = text.htmlFor;
        input.name = name;
        input.required = true;
        wrapper.append(text, input);
        $("extra-filters").append(wrapper);
    });
}

function changeSource() {
    state.requestId++;
    state.loading = false;
    state.source = $("source").value;
    state.page = 0;
    state.rows = [];
    state.columns = [];
    state.selected = -1;
    state.total = 0;
    hideEditor();
    buildFields();
    const table = state.mode === "table";
    const config = table ? state.options.tables.find(t => t.name === state.source) : state.options.features.find(f => String(f.id) === state.source);
    $("result-title").textContent = table ? `${config.label} 목록` : config.title;
    $("query-description").textContent = table ? "선택한 기본 테이블을 조회하고 레코드 한 건을 등록·수정·삭제합니다." : config.description;
    $("pagination").hidden = true;
    empty();
    setStatus(table ? "테이블을 조회하고 있습니다." : "조건을 선택한 뒤 조회하세요.");
    updateActions();
    if (table) search();
}

function changeMode() {
    state.mode = $("mode").value;
    const table = state.mode === "table";
    $("source-label").textContent = table ? "기본 테이블" : "조회 기능";
    $("source").replaceChildren();
    (table ? state.options.tables : state.options.features).forEach(item => {
        $("source").add(new Option(table ? `${item.name} · ${item.label}` : `Q${item.id}. ${item.title}`, table ? item.name : item.id));
    });
    changeSource();
}

async function search(successMessage = "") {
    const id = ++state.requestId;
    const table = state.mode === "table";
    const source = state.source;
    if (!table && !$("search-form").reportValidity()) return;
    const params = new URLSearchParams(new FormData($("search-form")));
    if (params.has("start_date") && params.get("start_date") > params.get("end_date")) {
        setStatus("종료일은 시작일 이후로 선택하세요.", "error");
        $("filter-end_date").focus();
        return;
    }
    params.set("query", source);
    state.loading = true;
    state.selected = -1;
    hideEditor();
    $("search-form").setAttribute("aria-busy", "true");
    document.querySelector(".results").setAttribute("aria-busy", "true");
    setStatus("조회 중입니다…");
    updateActions();
    try {
        const data = await api(table ? `/api/tables/${source}?page=${state.page}` : `/api/query?${params}`);
        if (id !== state.requestId) return;
        state.columns = data.columns;
        state.rows = data.rows;
        state.total = data.total;
        state.pageSize = data.page_size || 50;
        if (table && !data.rows.length && state.page > 0) {
            state.page = Math.max(0, Math.ceil(data.total / state.pageSize) - 1);
            return search(successMessage);
        }
        renderTable();
        setStatus(successMessage || (table ? "행을 선택하면 수정·삭제 버튼이 활성화됩니다." : `${data.total.toLocaleString("ko-KR")}건을 조회했습니다.`), successMessage ? "success" : "");
    } catch (error) {
        if (id !== state.requestId) return;
        state.rows = [];
        state.columns = [];
        state.total = 0;
        empty("조회하지 못했습니다. 조건을 확인한 뒤 다시 조회하세요.");
        $("pagination").hidden = true;
        setStatus(error.message, "error");
    } finally {
        if (id === state.requestId) {
            state.loading = false;
            $("search-form").setAttribute("aria-busy", "false");
            document.querySelector(".results").setAttribute("aria-busy", "false");
            updateActions();
        }
    }
}

function showEditor(action) {
    if (state.mode !== "table" || (action === "update" && state.selected < 0)) return;
    state.editing = action;
    const record = action === "update" ? state.rows[state.selected].values : {};
    $("editor-title").textContent = action === "insert" ? `${state.source} · 레코드 추가` : `${state.source} · 선택 레코드 수정`;
    $("save-button").textContent = action === "insert" ? "등록" : "변경 저장";
    $("editor-fields").replaceChildren();
    state.columns.forEach(column => {
        const wrapper = document.createElement("label");
        const text = document.createElement("span");
        text.textContent = `${label(column.name)}${column.key ? " *" : ""}`;
        const detail = document.createElement("small");
        detail.textContent = `${column.name} · ${column.type}`;
        const input = document.createElement("input");
        input.name = column.name;
        input.value = record[column.name] ?? "";
        if (/NUMERIC|INT|REAL|FLOAT|DOUBLE|DECIMAL/i.test(column.type)) {
            input.type = "number";
            input.step = "any";
        } else {
            input.type = "text";
            input.placeholder = /TIMESTAMP|DATE/i.test(column.type) ? "예: 2026-11-30 12:00:00" : "빈 칸은 NULL";
        }
        input.required = column.key || column.required;
        input.readOnly = action === "update" && column.key;
        wrapper.append(text, input, detail);
        $("editor-fields").append(wrapper);
    });
    $("editor-error").hidden = true;
    $("editor").hidden = false;
    const first = $("editor-fields").querySelector("input:not([readonly])");
    if (first) first.focus({ preventScroll: true });
    $("editor").scrollIntoView({ block: "nearest" });
}

async function writeRecord(action, values = null) {
    const record = state.rows[state.selected];
    if (action !== "insert" && !record) return;
    if (action === "delete" && !window.confirm(`${state.source}의 선택한 레코드 한 건을 삭제할까요?`)) return;
    state.saving = true;
    const editing = state.editing;
    $("save-button").disabled = true;
    $("cancel-button").disabled = true;
    $("save-button").textContent = "저장 중…";
    updateActions();
    try {
        const data = await api(`/api/tables/${state.source}`, {
            method: "POST",
            headers: { "Content-Type": "application/json", "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content },
            body: JSON.stringify({ action, values, token: record?.token })
        });
        state.options = await api("/api/options").catch(() => state.options);
        await search(data.message);
    } catch (error) {
        setStatus(error.message, "error");
        if (!$("editor").hidden) {
            $("editor-error").textContent = error.message;
            $("editor-error").hidden = false;
        }
    } finally {
        state.saving = false;
        $("save-button").disabled = false;
        $("cancel-button").disabled = false;
        $("save-button").textContent = editing === "insert" ? "등록" : "변경 저장";
        updateActions();
    }
}

$("mode").addEventListener("change", changeMode);
$("source").addEventListener("change", changeSource);
$("search-form").addEventListener("submit", event => { event.preventDefault(); state.page = 0; search(); });
$("insert-button").addEventListener("click", () => showEditor("insert"));
$("update-button").addEventListener("click", () => showEditor("update"));
$("delete-button").addEventListener("click", () => writeRecord("delete"));
$("cancel-button").addEventListener("click", () => { hideEditor(); $("insert-button").focus(); });
$("record-form").addEventListener("submit", event => {
    event.preventDefault();
    const values = Object.fromEntries(new FormData($("record-form")));
    if (state.editing === "update") {
        const original = state.rows[state.selected].values;
        Object.keys(values).forEach(key => { if (values[key] === String(original[key] ?? "")) values[key] = original[key]; });
    }
    writeRecord(state.editing, values);
});
$("prev-button").addEventListener("click", () => { state.page--; search(); });
$("next-button").addEventListener("click", () => { state.page++; search(); });

(async () => {
    try {
        state.options = await api("/api/options");
        changeMode();
    } catch (error) { setStatus(error.message + " 페이지를 새로고침하세요.", "error"); }
})();
