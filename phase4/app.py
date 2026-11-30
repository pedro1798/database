from contextlib import closing
from datetime import date, datetime
from pathlib import Path
import math
import os
import re
import secrets
import sqlite3

from flask import Flask, jsonify, render_template, request, session
from itsdangerous import BadSignature, URLSafeTimedSerializer

app = Flask(__name__)
app.secret_key = os.environ.get("FLASK_SECRET_KEY") or secrets.token_hex(32)
app.config.update(MAX_CONTENT_LENGTH=1024 * 1024, SESSION_COOKIE_SAMESITE="Lax")
DB_PATH = Path(__file__).with_name("db_proj.sqlite3")
PAGE_SIZE = 50
signer = URLSafeTimedSerializer(app.secret_key, salt="phase4-row")

# 허용할 테이블만 지정하고 PK/필수 컬럼은 실제 DB에서 읽는다.
TABLES = {
    "INGREDIENT": "재료",
    "INGREDIENT_TYPE": "재료 유형",
    "STORE": "매장",
    "PROVIDER": "공급자",
    "INVENTORY_BATCH": "입고 배치",
    "STOCK_OUT": "출고",
    "RECIPE": "레시피",
    "CONSISTS_OF": "레시피 구성",
    "SALE": "판매",
    "SETS_POLICY_FOR": "발주 정책",
}
FEATURES = {
    1: ("재료 재고 확인", ["store_name", "ingredient_name"], "선택한 매장과 재료의 현재 재고를 확인합니다."),
    2: ("메뉴별 판매량·매출", ["store_name", "start_date", "end_date"], "선택한 기간의 메뉴별 판매량과 매출을 확인합니다."),
    3: ("자주 사용하는 재료", ["store_name"], "오늘을 제외한 최근 7일간 사용 횟수와 사용량을 확인합니다."),
    4: ("재료 폐기량", ["store_name", "start_date", "end_date"], "선택한 기간의 재료별 폐기량을 확인합니다."),
    5: ("공급자별 재료 가격", ["ingredient_name"], "공급자별 최소·최대·평균 매입단가와 최근 입고 단가를 확인합니다."),
    6: ("메뉴별 마진율", ["store_name"], "평균 매입단가로 계산한 메뉴별 재료비와 마진율을 확인합니다."),
    7: ("재주문 시점 예측", ["store_name"], "최근 30일의 평균 출고량으로 재주문 기준에 도달할 날짜를 예측합니다."),
    8: ("재료 유형별 사용량", ["store_name", "ingredient_type"], "오늘 사용한 재료를 선택한 유형으로 조회합니다."),
    9: ("매장별 매출 순위", [], "오늘을 제외한 최근 30일의 매출 합계와 하루 최고 매출을 확인합니다."),
    10: ("공통 재료 레시피", ["ingredient_name1", "ingredient_name2"], "선택한 두 재료가 모두 들어가는 레시피를 조회합니다."),
}


class InputError(Exception):
    def __init__(self, message, status=400):
        self.message, self.status = message, status


def quote(name):
    return '"' + name.replace('"', '""') + '"'


def connect(write=False):
    path = Path(app.config.get("DB_PATH", DB_PATH)).resolve()
    conn = sqlite3.connect(path.as_uri() + ("?mode=rw" if write else "?mode=ro"),
                           uri=True, timeout=5, isolation_level=None)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    return conn


def schema(conn, table):
    if table not in TABLES:
        raise InputError("허용되지 않은 테이블입니다.")
    rows = conn.execute(f"PRAGMA table_info({quote(table)})").fetchall()
    if not rows:
        raise InputError("테이블을 찾을 수 없습니다.", 404)
    return [{"name": r["name"], "type": r["type"],
             "key": bool(r["pk"]), "required": bool(r["notnull"])}
            for r in rows]


def load_queries():
    text = Path(__file__).with_name("SQLQuery_sqlite.sql").read_text()
    marks = list(re.finditer(r"^-- Query (\d+):[^\n]*$", text, re.M))
    result = {}
    for i, match in enumerate(marks):
        number = int(match.group(1))
        if number not in FEATURES:
            continue
        end = marks[i + 1].start() if i + 1 < len(marks) else len(text)
        sql = re.sub(r"/\*.*?\*/", "", text[match.end():end], flags=re.S)
        result[number] = re.sub(r"--[^\n]*", "", sql).strip()
    if set(result) != set(FEATURES):
        raise RuntimeError("SQLQuery_sqlite.sql의 Q1~Q10을 확인하세요.")
    return result


QUERIES = load_queries()


@app.get("/")
def index():
    session.setdefault("csrf", secrets.token_hex(32))
    return render_template("index.html", csrf=session["csrf"])


@app.get("/api/options")
def options():
    with closing(connect()) as conn:
        def values(sql):
            return [r[0] for r in conn.execute(sql) if r[0] is not None]
        stores = values("SELECT DISTINCT STORE_NAME FROM STORE ORDER BY STORE_NAME")
        ingredients = values("SELECT DISTINCT NAME FROM INGREDIENT ORDER BY NAME")
        types = values('SELECT DISTINCT "TYPE" FROM INGREDIENT_TYPE ORDER BY "TYPE"')
        last_sale = conn.execute("SELECT MAX(DATE(SALES_DATE / 1000.0, 'unixepoch', 'localtime')) FROM SALE").fetchone()[0]
    return jsonify(
        features=[{"id": n, "title": v[0], "fields": v[1], "description": v[2]}
                  for n, v in FEATURES.items()],
        tables=[{"name": k, "label": v} for k, v in TABLES.items()],
        stores=stores, ingredients=ingredients, types=types,
        default_date=last_sale or date.today().isoformat(),
    )


@app.get("/api/query")
def query():
    try:
        number = int(request.args.get("query", ""))
    except ValueError:
        raise InputError("조회 기능을 선택하세요.")
    if number not in FEATURES:
        raise InputError("지원하지 않는 조회 기능입니다.")
    fields = FEATURES[number][1]
    args = {key: request.args.get(key, "").strip() for key in fields}
    if any(not value for value in args.values()):
        raise InputError("조회 조건을 모두 선택하세요.")
    for key in ("start_date", "end_date"):
        if key in args:
            try:
                args[key] = date.fromisoformat(args[key]).isoformat()
            except ValueError:
                raise InputError("날짜를 올바르게 선택하세요.")
    if "start_date" in args and args["start_date"] > args["end_date"]:
        raise InputError("종료일은 시작일 이후로 선택하세요.")
    if number == 2:
        params = args
    elif number == 4:
        params = (args["store_name"], args["start_date"].replace("-", ""), args["end_date"].replace("-", ""))
    elif number == 8:
        params = (args["ingredient_type"], args["store_name"])
    else:
        params = tuple(args[key] for key in fields)
    with closing(connect()) as conn:
        cursor = conn.execute(QUERIES[number], params)
        columns = [c[0] for c in cursor.description]
        rows = [list(row) for row in cursor.fetchall()]
    return jsonify(columns=columns, rows=rows, total=len(rows))


@app.get("/api/tables/<table>")
def table_rows(table):
    try:
        page = max(0, int(request.args.get("page", 0)))
    except ValueError:
        raise InputError("페이지 번호가 올바르지 않습니다.")
    with closing(connect()) as conn:
        columns = schema(conn, table)
        names = [c["name"] for c in columns]
        conn.execute("BEGIN")
        total = conn.execute(f"SELECT COUNT(*) FROM {quote(table)}").fetchone()[0]
        records = conn.execute(
            f"SELECT rowid AS __record_id, * FROM {quote(table)} ORDER BY rowid LIMIT ? OFFSET ?",
            (PAGE_SIZE, page * PAGE_SIZE)).fetchall()
        rows = []
        for record in records:
            values = {name: record[name] for name in names}
            token = signer.dumps({"table": table, "id": record["__record_id"], "values": values})
            rows.append({"values": values, "token": token})
        conn.rollback()
    return jsonify(columns=columns, rows=rows, total=total, page=page, page_size=PAGE_SIZE)


def convert(value, column):
    if value is None or value == "":
        return None
    kind = column["type"].upper()
    if any(k in kind for k in ("NUMERIC", "INT", "REAL", "FLOAT", "DOUBLE", "DECIMAL")):
        try:
            if isinstance(value, str) and re.fullmatch(r"[+-]?\d+", value.strip()):
                number = int(value)
                if not -(2 ** 63) <= number < 2 ** 63:
                    raise ValueError()
                return number
            number = float(value)
            if not math.isfinite(number):
                raise ValueError()
            return number
        except (ValueError, TypeError, OverflowError):
            raise InputError(f'{column["name"]}에 유효한 숫자를 입력하세요.')
    value = str(value)
    if "TIMESTAMP" in kind or kind == "DATE":
        try:
            # Export된 DB와 Q1~Q10은 날짜를 밀리초 타임스탬프로 사용한다.
            milliseconds = int(value) if re.fullmatch(r"[+-]?\d+", value) else int(datetime.fromisoformat(value).timestamp() * 1000)
            if not -(2 ** 63) <= milliseconds < 2 ** 63:
                raise ValueError()
            return milliseconds
        except (ValueError, OverflowError, OSError):
            raise InputError(f'{column["name"]} 날짜 형식을 확인하세요. 예: 2026-11-30 12:00:00')
    return value


def check_stock(conn, table, action, values, record_id):
    # PK/FK/CHECK는 DB가 검사하고, 여러 행의 합계가 필요한 재고만 검사한다.
    if action == "delete":
        return
    if table == "STOCK_OUT":
        if values["QUANTITY"] is None or values["BATCH_ID"] is None:
            return  # NOT NULL 제약이 처리한다.
        batch = conn.execute("SELECT RECEIVED_QUANTITY FROM INVENTORY_BATCH WHERE BATCH_ID = ?", (values["BATCH_ID"],)).fetchone()
        if batch is None:
            return  # FK 제약이 처리한다.
        used = conn.execute("SELECT COALESCE(SUM(QUANTITY), 0) FROM STOCK_OUT WHERE BATCH_ID = ? AND rowid != ?", (values["BATCH_ID"], record_id or -1)).fetchone()[0]
        if used + values["QUANTITY"] > batch[0]:
            raise InputError("출고량이 남은 재고보다 많습니다.", 409)
    if table == "INVENTORY_BATCH":
        received = values["RECEIVED_QUANTITY"]
        if received is None:
            return  # NOT NULL 제약이 처리한다.
        used = conn.execute("SELECT COALESCE(SUM(QUANTITY), 0) FROM STOCK_OUT WHERE BATCH_ID = ?", (values["BATCH_ID"],)).fetchone()[0]
        if received < used:
            raise InputError("입고량은 이미 출고한 수량 이상이어야 합니다.", 409)


@app.post("/api/tables/<table>")
def mutate(table):
    csrf = session.get("csrf")
    if not csrf or not secrets.compare_digest(csrf, request.headers.get("X-CSRF-Token", "")):
        raise InputError("페이지를 새로고침한 뒤 다시 시도하세요.", 403)
    data = request.get_json(silent=True)
    if not isinstance(data, dict) or data.get("action") not in ("insert", "update", "delete"):
        raise InputError("올바른 작업을 선택하세요.")
    action = data["action"]
    with closing(connect(write=True)) as conn:
        columns = schema(conn, table)
        names = [c["name"] for c in columns]
        keys = [column["name"] for column in columns if column["key"]]
        if not keys:
            raise InputError("DB 제약조건 마이그레이션을 먼저 실행하세요.", 503)
        # SQLite는 BEGIN IMMEDIATE로 쓰기 작업을 직렬화한다.
        conn.execute("BEGIN IMMEDIATE")
        try:
            original, record_id = {}, None
            if action != "insert":
                try:
                    snapshot = signer.loads(data.get("token", ""), max_age=3600)
                except BadSignature:
                    raise InputError("선택 정보가 만료되었습니다. 다시 조회하세요.", 409)
                if snapshot.get("table") != table:
                    raise InputError("선택한 테이블이 다릅니다.")
                record_id = snapshot["id"]
                row = conn.execute(f"SELECT * FROM {quote(table)} WHERE rowid = ?", (record_id,)).fetchone()
                if row is None or dict(row) != snapshot["values"]:
                    raise InputError("다른 사용자가 변경하거나 삭제했습니다. 다시 조회하세요.", 409)
                original = dict(row)
            values = {}
            if action != "delete":
                incoming = data.get("values")
                if not isinstance(incoming, dict) or set(incoming) != set(names):
                    raise InputError("입력 컬럼이 올바르지 않습니다.")
                for column in columns:
                    name = column["name"]
                    values[name] = original[name] if action == "update" and incoming[name] == original[name] else convert(incoming[name], column)
                if action == "update" and any(values[key] != original[key] for key in keys):
                    raise InputError("기존 레코드의 식별 컬럼은 변경할 수 없습니다.")
            check_stock(conn, table, action, values, record_id)
            if action == "insert":
                conn.execute(f"INSERT INTO {quote(table)} ({', '.join(map(quote, names))}) VALUES ({', '.join('?' for _ in names)})", tuple(values[n] for n in names))
            elif action == "update":
                changes = [n for n in names if n not in keys]
                if not changes:
                    raise InputError("수정 가능한 컬럼이 없습니다.")
                conn.execute(f"UPDATE {quote(table)} SET {', '.join(quote(n) + ' = ?' for n in changes)} WHERE rowid = ?", tuple(values[n] for n in changes) + (record_id,))
            else:
                conn.execute(f"DELETE FROM {quote(table)} WHERE rowid = ?", (record_id,))
            conn.commit()
        except Exception:
            conn.rollback()
            raise
    return jsonify(message={"insert": "레코드를 등록했습니다.", "update": "레코드를 수정했습니다.", "delete": "레코드를 삭제했습니다."}[action])


@app.errorhandler(InputError)
def invalid(error):
    return jsonify(error=error.message), error.status


@app.errorhandler(sqlite3.Error)
def database_error(error):
    app.logger.exception("SQLite operation failed")
    if "locked" in str(error).lower():
        return jsonify(error="다른 사용자가 처리 중입니다. 잠시 후 다시 시도하세요."), 503
    if isinstance(error, sqlite3.IntegrityError):
        detail = str(error).upper()
        if "FOREIGN KEY" in detail:
            message = "참조 데이터가 없거나 다른 레코드에서 참조 중입니다."
        elif "UNIQUE" in detail or "PRIMARY KEY" in detail:
            message = "같은 식별값을 가진 레코드가 이미 있습니다."
        elif "NOT NULL" in detail:
            message = "필수 컬럼을 모두 입력하세요."
        else:
            message = "수량은 양수, 가격·입고량·발주 기준은 0 이상이어야 합니다."
        return jsonify(error=message), 409
    return jsonify(error="DB 작업에 실패했습니다. 서버 로그를 확인하세요."), 500


@app.after_request
def no_cache(response):
    if request.path.startswith("/api/") or request.path == "/":
        response.headers["Cache-Control"] = "no-store"
    return response


if __name__ == "__main__":
    app.run(host="127.0.0.1", port=5000)
