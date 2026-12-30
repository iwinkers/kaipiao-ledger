#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
将《公司信息.xlsx》解析为「少年先生的会计助手」App 的 seed.json。

设计原则：
1. A 列“序号”出现数字即开始一家新公司；其后 A 为空的行属于该公司补充行
   （多联系人 / 海关代码 / 邮箱 / 政务密码 / 别名等）。
2. 结构化提取高频字段（税号、国税密码、个税密码、联系人、账号）。
3. 难以归类的单元格统一生成 InfoItem，且每家公司保留 rawRows（原始 9 列），
   保证 Excel 里的任何内容都不丢失、可追溯。
"""
import json
import re
import sys
import uuid
from pathlib import Path

import openpyxl

COLS = ["A", "B", "C", "D", "E", "F", "G", "H", "I"]
# 列下标
C_ORDER, C_NAME, C_PERSON, C_PHONE, C_TAXNO, C_TAXPWD, C_PITPWD, C_ACCT, C_NOTE = range(9)

NS = uuid.UUID("6f9619ff-8b86-d011-b42d-00cf4fc964ff")  # 固定命名空间


def uid(*parts) -> str:
    return str(uuid.uuid5(NS, "|".join(str(p) for p in parts)))


def cell_text(v) -> str:
    if v is None:
        return ""
    if isinstance(v, bool):
        return "是" if v else "否"
    if isinstance(v, float):
        if v.is_integer():
            return str(int(v))
        return repr(v)
    if isinstance(v, int):
        return str(v)
    return str(v).strip()


BANK_KEYWORDS = ("工行", "农行", "中行", "建行", "瑞丰", "农商", "银行", "交行",
                 "招行", "邮政", "信用社", "农合", "杭州银行", "绍兴银行")
CUSTOMS_RE = re.compile(r"海关代码?\s*[:：]?\s*([0-9A-Za-z]+)")
# “购选平台密码12345678” / “政务网登陆密码：Jh@123456” 这类前缀+值
PREFIX_VALUE_RE = re.compile(
    r"^\s*([\u4e00-\u9fa5A-Za-z0-9（）()]{2,14}?"
    r"(?:密码|帐号|账号|代码|邮箱|帐号密码|登陆密码|登录密码))"
    r"\s*[:：]?\s*(.+?)\s*$"
)


def classify(label: str, value: str) -> str:
    text = f"{label} {value}"
    # 海关代码、密码类优先（密码值里可能恰好含 @，不能被邮箱规则抢先）
    if "海关" in text:
        return "customs"
    if "密码" in text or "password" in text.lower():
        return "credential"
    if "@" in value or "邮箱" in label or "邮件" in label:
        return "email"
    if any(k in label for k in BANK_KEYWORDS) or (
        re.fullmatch(r"[0-9][0-9\s]{6,}", value) and any(k in label for k in ("账号", "帐号", "卡号"))
    ):
        return "bankAccount"
    if "税号" in label or "纳税人识别号" in label:
        return "tax"
    return "other"


def split_label_value(text: str, default_label: str):
    """把一个混杂文本拆成 (label, value)；拆不开就用默认 label。"""
    text = text.strip()
    if not text:
        return None
    # 多行：首行短标题 + 其余内容
    if "\n" in text or "\r" in text:
        lines = [ln.strip() for ln in re.split(r"[\r\n]+", text) if ln.strip()]
        if len(lines) >= 2 and len(lines[0]) <= 14:
            label = lines[0].rstrip("：:")
            value = "\n".join(lines[1:])
            return label, value
        return default_label, text
    m = PREFIX_VALUE_RE.match(text)
    if m and m.group(2):
        return m.group(1), m.group(2)
    return default_label, text


def make_item(order: int, idx: int, label: str, value: str, kind: str = None,
              secret: bool = False) -> dict:
    label = (label or "").strip()
    value = (value or "").strip()
    if kind is None:
        kind = classify(label, value)
    if secret or kind == "credential":
        secret = True
    return {
        "id": uid(order, "item", idx, label, value),
        "label": label,
        "value": value,
        "kind": kind,
        "secret": secret,
    }


def parse_account_note(order: int, h: str, i: str, item_start: int):
    """处理 H(帐号) 与 I(备注) 两列，返回 (items, next_idx)。"""
    items = []
    idx = item_start
    h = (h or "").strip()
    i = (i or "").strip()

    i_is_short_single = bool(i) and ("\n" not in i and "\r" not in i) and len(i) <= 8

    if h:
        # H 本身可能是“前缀+值”（如 购选平台密码12345678），而非纯账号
        looks_like_plain_number = bool(re.fullmatch(r"[0-9][0-9\s]*[0-9Xx]?", h)) or "@" in h
        if not looks_like_plain_number:
            lv = split_label_value(h, "其他账号")
            if lv:
                items.append(make_item(order, idx, lv[0], lv[1]))
                idx += 1
        else:
            label = "账号"
            kind = "bankAccount" if re.fullmatch(r"[0-9\s]{8,}", h.replace(" ", "")) else classify("账号", h)
            if i_is_short_single and any(k in i for k in BANK_KEYWORDS):
                label, kind = i, "bankAccount"
            elif i_is_short_single and ("邮箱" in i or "@" in h):
                label, kind = "邮箱", "email"
            items.append(make_item(order, idx, label, h, kind=kind))
            idx += 1

        # I 作为备注：若已被用作银行/邮箱短标签则不重复；否则单独保留
        if i:
            used_as_label = (
                i_is_short_single
                and (any(k in i for k in BANK_KEYWORDS) or "邮箱" in i)
            )
            if not used_as_label:
                lv = split_label_value(i, "备注")
                if lv:
                    items.append(make_item(order, idx, lv[0], lv[1]))
                    idx += 1
    elif i:
        lv = split_label_value(i, "备注")
        if lv:
            items.append(make_item(order, idx, lv[0], lv[1]))
            idx += 1

    return items, idx


def parse_sheet(xlsx_path: Path):
    wb = openpyxl.load_workbook(xlsx_path, data_only=True)
    ws = wb["公司信息"] if "公司信息" in wb.sheetnames else wb.active

    rows = []
    for r in ws.iter_rows(min_row=2, values_only=False):
        vals = [cell_text(c.value) for c in r[:9]]
        # 补齐 9 列
        vals += [""] * (9 - len(vals))
        if any(v for v in vals):
            rows.append(vals)

    # 按 A 列序号分组
    groups = []
    current = None
    for vals in rows:
        order_raw = vals[C_ORDER]
        is_new = False
        order = None
        if order_raw:
            m = re.match(r"^(\d+)$", order_raw)
            if m:
                order = int(m.group(1))
                is_new = True
        if is_new:
            current = {"order": order, "rows": [vals]}
            groups.append(current)
        else:
            if current is None:
                current = {"order": 0, "rows": []}
                groups.append(current)
            current["rows"].append(vals)

    companies = []
    for g in groups:
        order = g["order"]
        grows = g["rows"]
        first = grows[0]

        name = first[C_NAME]
        aliases = []
        contacts = []
        seen_contacts = set()
        items = []
        idx = 0

        tax_number = first[C_TAXNO]
        tax_pwd = first[C_TAXPWD]
        pit_pwd = first[C_PITPWD]

        # 联系人：遍历所有行 C/D
        for vals in grows:
            person = vals[C_PERSON]
            phone = vals[C_PHONE]
            if person or phone:
                key = (person, phone)
                if key not in seen_contacts:
                    seen_contacts.add(key)
                    contacts.append({
                        "id": uid(order, "contact", person, phone),
                        "name": person,
                        "phone": phone,
                    })

        # 别名 + 后续行的补充字段
        for ri, vals in enumerate(grows):
            if ri > 0:
                b = vals[C_NAME]
                if b and b != name and b not in aliases:
                    aliases.append(b)

                # 后续行的 E/F（罕见，合并之外的补充）
                if vals[C_TAXNO]:
                    items.append(make_item(order, idx, "国税税号", vals[C_TAXNO], "tax")); idx += 1
                if vals[C_TAXPWD]:
                    items.append(make_item(order, idx, "国税密码", vals[C_TAXPWD], "credential", True)); idx += 1

                g6 = vals[C_PITPWD]
                if g6:
                    cm = CUSTOMS_RE.search(g6)
                    if cm or "海关" in g6:
                        val = cm.group(1) if cm else g6
                        items.append(make_item(order, idx, "海关代码", val, "customs")); idx += 1
                    else:
                        lv = split_label_value(g6, "补充信息")
                        items.append(make_item(order, idx, lv[0], lv[1])); idx += 1

            # H/I 每行都处理（首行 + 补充行）
            acct_items, idx = parse_account_note(order, vals[C_ACCT], vals[C_NOTE], idx)
            items.extend(acct_items)

        # 标准密码字段也进入可复制体系（保留独立字段，UI 高频展示）
        company = {
            "id": uid(order, "company", name),
            "order": order,
            "name": name,
            "aliases": aliases,
            "taxNumber": tax_number,
            "taxPassword": tax_pwd,
            "personalTaxPassword": pit_pwd,
            "contacts": contacts,
            "items": items,
            "rawRows": grows,
        }
        companies.append(company)

    companies.sort(key=lambda c: (c["order"] == 0, c["order"]))
    return companies


def main():
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / "Resources" / "公司信息.xlsx"
    out = Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).resolve().parents[1] / "Resources" / "seed.json"
    if not src.exists():
        # 兜底默认桌面路径
        src = Path("/Users/iwinkers/Desktop/发票/公司信息.xlsx")

    companies = parse_sheet(src)
    payload = {
        "schemaVersion": 1,
        "source": src.name,
        "companyCount": len(companies),
        "companies": companies,
    }
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(payload, ensure_ascii=False, indent=2), encoding="utf-8")

    print(f"解析完成：{len(companies)} 家公司 -> {out}")
    print("=" * 70)
    for c in companies:
        multi = f" 多行x{len(c['rawRows'])}" if len(c["rawRows"]) > 1 else ""
        alias = f" 别名={c['aliases']}" if c["aliases"] else ""
        print(f"[{c['order']:>2}] {c['name']:<6} 联系人{len(c['contacts'])} "
              f"条目{len(c['items'])} 税号{'有' if c['taxNumber'] else '无'}"
              f"{alias}{multi}")
    print("=" * 70)
    # 重点核对跨行公司
    for c in companies:
        if len(c["rawRows"]) > 1 or c["aliases"]:
            print(json.dumps(c, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
