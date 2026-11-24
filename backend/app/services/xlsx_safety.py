"""Hardened .xlsx reading: archive inspection, size/row/column limits, strict headers, Decimal money."""
import io
import re
import zipfile
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from typing import Any, Dict, List, Optional, Tuple

import openpyxl

MAX_UPLOAD_BYTES = 10 * 1024 * 1024
MAX_UNCOMPRESSED_BYTES = 60 * 1024 * 1024
MAX_ZIP_ENTRIES = 200
MAX_COMPRESSION_RATIO = 100
MAX_DATA_ROWS = 5000
MAX_COLUMNS = 30
MAX_MAJOR_UNITS = Decimal("1000000000")   # 1e9 major units (1e11 minor) for any price
MAX_STOCK = 1_000_000_000

_DANGEROUS_PARTS = ("vbaproject.bin", "vbaprojectsignature.bin", "activex", "macrosheets", "oleobject")


class XlsxRejected(ValueError):
    """Raised with a client-safe message when a workbook is refused."""


def inspect_archive(data: bytes) -> None:
    """Rejects ZIP bombs, macro-enabled and malformed workbooks BEFORE openpyxl decompresses anything."""
    if len(data) > MAX_UPLOAD_BYTES:
        raise XlsxRejected("File exceeds the 10MB upload limit.")
    if not data.startswith(b"PK\x03\x04"):
        raise XlsxRejected("Invalid file format. Only standard Microsoft Excel (.xlsx) workbooks are accepted.")
    try:
        zf = zipfile.ZipFile(io.BytesIO(data))
        infos = zf.infolist()
    except zipfile.BadZipFile:
        raise XlsxRejected("The file is not a valid .xlsx workbook.")
    if len(infos) > MAX_ZIP_ENTRIES:
        raise XlsxRejected("Workbook structure is too complex.")
    total = 0
    names = []
    for i in infos:
        name = i.filename.replace("\\", "/")
        low = name.lower()
        if name.startswith("/") or ".." in name.split("/"):
            raise XlsxRejected("The file is not a valid .xlsx workbook.")
        if any(p in low for p in _DANGEROUS_PARTS):
            raise XlsxRejected("Macro-enabled or embedded-object workbooks are not accepted. Save as a plain .xlsx.")
        total += i.file_size
        if total > MAX_UNCOMPRESSED_BYTES:
            raise XlsxRejected("Workbook expands to an unsafe size.")
        if i.compress_size > 0 and i.file_size / i.compress_size > MAX_COMPRESSION_RATIO and i.file_size > 1_000_000:
            raise XlsxRejected("Workbook compression ratio is unsafe.")
        names.append(low)
    if "[content_types].xml" not in names or not any(n.startswith("xl/") for n in names):
        raise XlsxRejected("The file is not a valid .xlsx workbook.")
    try:
        ct = zf.read("[Content_Types].xml").decode("utf-8", "ignore").lower()
    except KeyError:
        raise XlsxRejected("The file is not a valid .xlsx workbook.")
    if "macroenabled" in ct:
        raise XlsxRejected("Macro-enabled workbooks are not accepted. Save as a plain .xlsx.")


def read_rows(data: bytes, sheet_name: Optional[str] = None) -> List[Tuple[Any, ...]]:
    """Returns header + data rows (values only, cached values not formulas), capped at MAX_DATA_ROWS."""
    inspect_archive(data)
    try:
        wb = openpyxl.load_workbook(io.BytesIO(data), read_only=True, data_only=False)
    except Exception:
        raise XlsxRejected("Could not read the workbook. Make sure it is a valid .xlsx file.")
    try:
        ws = wb[sheet_name] if sheet_name and sheet_name in wb.sheetnames else wb.worksheets[0]
        rows: List[Tuple[Any, ...]] = []
        for r in ws.iter_rows(min_row=1, max_row=MAX_DATA_ROWS + 2, max_col=MAX_COLUMNS + 1, values_only=True):
            r = list(r)
            while r and (r[-1] is None or (isinstance(r[-1], str) and r[-1].strip() == "")):
                r.pop()  # read-only sheets may pad rows to the declared sheet width
            rows.append(tuple(r))
        if len(rows) > MAX_DATA_ROWS + 1:
            raise XlsxRejected(f"Too many rows: at most {MAX_DATA_ROWS} products per import.")
        if rows and len(rows[0]) > MAX_COLUMNS:
            raise XlsxRejected(f"Too many columns: at most {MAX_COLUMNS}.")
        return rows
    except XlsxRejected:
        raise
    except Exception:
        raise XlsxRejected("Could not read the workbook. Make sure it is a valid .xlsx file.")
    finally:
        wb.close()


def normalize_header(text: Any) -> str:
    s = "" if text is None else str(text).strip().lower()
    s = re.sub(r"\([^)]*\)", "", s)      # "(yes/no)"
    s = re.sub(r"[*]", "", s)
    return re.sub(r"\s+", " ", s).strip()


def to_minor_units(raw: Any, scale: int = 100, max_major: Decimal = MAX_MAJOR_UNITS) -> int:
    """Decimal conversion: no binary-float rounding, bounded, rejects NaN/inf/bool/negatives."""
    if isinstance(raw, bool):
        raise ValueError("not a number")
    try:
        d = Decimal(str(raw).strip())
    except (InvalidOperation, ValueError):
        raise ValueError("not a number")
    if not d.is_finite():
        raise ValueError("not a finite number")
    if d < 0:
        raise ValueError("cannot be negative")
    if d > max_major:
        raise ValueError("value is too large")
    return int((d * scale).quantize(Decimal("1"), rounding=ROUND_HALF_UP))


def to_whole_number(raw: Any, maximum: int = MAX_STOCK) -> int:
    if isinstance(raw, bool):
        raise ValueError("not a number")
    try:
        d = Decimal(str(raw).strip())
    except (InvalidOperation, ValueError):
        raise ValueError("not a number")
    if not d.is_finite():
        raise ValueError("not a finite number")
    if d != d.to_integral_value():
        raise ValueError("must be a whole number")
    if d < 0:
        raise ValueError("cannot be negative")
    if d > maximum:
        raise ValueError("value is too large")
    return int(d)


_FORMULA_START = ("=", "+", "-", "@")


def safe_export_text(value: Any) -> Any:
    """Neutralises spreadsheet formula injection in any text written to an export."""
    if not isinstance(value, str):
        return value
    stripped = value.lstrip(" \t\r\n\x00\x0b\x0c")
    if (stripped and stripped[0] in _FORMULA_START) or (value and value[0] in "\t\r\n\x00"):
        return "'" + value
    return value


def sanitize_workbook(wb: "openpyxl.Workbook") -> None:
    """Applies `safe_export_text` to every text cell and forces string type, in every sheet."""
    for ws in wb.worksheets:
        for row in ws.iter_rows():
            for cell in row:
                if isinstance(cell.value, str):
                    cell.value = safe_export_text(cell.value)
                    cell.data_type = "s"
