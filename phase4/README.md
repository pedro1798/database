# 재료 및 판매 관리 서비스 채움

Flask와 SQLite로 Q1~Q10 조회 및 기본 테이블의 레코드 등록·수정·삭제를 제공합니다.

## 실행 환경

- Python 3.10 이상, Flask 3.1 이상 4 미만(`requirements.txt`)
- SQLite 3.46.1에서 검증했으며 `CEIL` 함수 지원 필요
- 실행 DB: Oracle에서 export한 `db_proj.sqlite3` — Oracle 접속 설정은 필요하지 않음
- `app.py`, `SQLQuery_sqlite.sql`, DB 파일, `templates/`, `static/`을 같은 프로젝트 구조로 유지

## 실행 방법

`app.py`가 있는 폴더에서 실행합니다.

```bash
python3 -m venv venv
source venv/bin/activate
python -m pip install -r requirements.txt
python app.py
```

브라우저에서 http://127.0.0.1:5000/ 에 접속합니다. 이미 서버가 실행 중이면 다시 실행하지 않아도 됩니다.

OCI 서버를 이용하면 로컬 PC에서 다음 터널을 열고 http://localhost:8080/ 에 접속합니다.

```bash
ssh -i ~/.ssh/oci-pedro1798_private_key -L 8080:localhost:5000 ubuntu@168.138.70.23
```

`FLASK_SECRET_KEY`는 선택 환경변수입니다. 고정된 세션 서명키가 필요하면 충분히 긴 임의 문자열로 설정합니다. 미설정 시 서버 재시작 후 화면을 새로고침해야 합니다.

## 사용 및 테스트

1. **기능 조회**에서 Q1~Q10을 선택하고 매장·재료·기간 등 표시된 조건을 선택한 뒤 **조회**합니다. 예: Q1 → `Gangnam Cafe` / `Coffee Beans`.
2. **기본 테이블 관리**에서 테이블을 선택합니다. **레코드 추가**로 등록하고, 행을 선택해 **선택 수정·선택 삭제**를 테스트합니다. 기존 값과 겹치지 않는 테스트 ID를 사용합니다.
3. 두 탭에서 같은 행을 조회한 뒤 한 탭에서 수정합니다. 다른 탭의 이전 값으로 저장하면 변경 충돌 메시지가 표시되어야 합니다.

쓰기 작업은 `BEGIN IMMEDIATE`와 COMMIT/ROLLBACK으로 처리하고, 수정·삭제는 원본값을 비교합니다. PK·FK·CHECK 제약 위반과 재고를 초과하는 출고는 거절합니다.

## 유의 사항

- 제공 DB에는 제약조건과 데모 데이터가 이미 적용되어 있습니다. `migrate_constraints.py`를 재실행할 필요가 없습니다.
- Q3은 최근 7일, Q7·Q9는 최근 30일, Q8은 오늘 기록을 사용합니다. 서버 현지시간이 기준이며, 날짜가 지나면 결과가 달라지거나 비어 있을 수 있습니다.
- DB를 수정하기 전 백업하고, 테스트 후 추가한 테스트 레코드를 정리하세요.
- AI 사용: OpenAI Codex를 SQL 변환, Flask·UI 코드 작성 및 수정, 샘플 데이터 구성, 제약조건 마이그레이션, 테스트 및 README 작성에 사용했습니다.
