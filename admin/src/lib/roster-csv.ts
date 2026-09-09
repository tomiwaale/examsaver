export interface RosterEntry {
  email: string;
  full_name: string | null;
  external_id: string | null;
}

export interface RosterParseResult {
  entries: RosterEntry[];
  skipped: { line: number; value: string; reason: string }[];
  duplicates: number;
}

/** Deliberately permissive — the authority on deliverability is the mail send. */
const EMAIL_RE = /^[^\s@,;]+@[^\s@,;]+\.[^\s@,;]{2,}$/;

const HEADER_ALIASES: Record<string, keyof RosterEntry> = {
  email: "email",
  "email address": "email",
  "e-mail": "email",
  mail: "email",
  name: "full_name",
  "full name": "full_name",
  fullname: "full_name",
  full_name: "full_name",
  student: "full_name",
  "student name": "full_name",
  id: "external_id",
  "student id": "external_id",
  external_id: "external_id",
  "matric no": "external_id",
  "matric number": "external_id",
  matric: "external_id",
  "reg no": "external_id",
  "registration number": "external_id",
};

/**
 * Splits one CSV line, honouring quoted fields and the doubled-quote escape.
 * Small enough to keep here rather than pull a parser in for one upload form.
 */
function splitLine(line: string): string[] {
  const cells: string[] = [];
  let current = "";
  let inQuotes = false;

  for (let i = 0; i < line.length; i++) {
    const char = line[i];

    if (inQuotes) {
      if (char === '"') {
        if (line[i + 1] === '"') {
          current += '"';
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        current += char;
      }
      continue;
    }

    if (char === '"') inQuotes = true;
    else if (char === "," || char === ";" || char === "\t") {
      cells.push(current);
      current = "";
    } else current += char;
  }

  cells.push(current);
  return cells.map((cell) => cell.trim());
}

function isHeaderRow(cells: string[]): boolean {
  return cells.some((cell) => HEADER_ALIASES[cell.toLowerCase()] !== undefined) &&
    !cells.some((cell) => EMAIL_RE.test(cell));
}

/**
 * Parses a pasted or uploaded class list into roster entries.
 *
 * Accepts a CSV with headers in any order, a headerless
 * "email,name,id" CSV, or a bare list of one email per line — orgs paste all
 * three and none of them should need explaining.
 */
export function parseRosterCsv(text: string): RosterParseResult {
  const lines = text.split(/\r\n|\r|\n/).filter((line) => line.trim().length > 0);
  const entries: RosterEntry[] = [];
  const skipped: RosterParseResult["skipped"] = [];
  const seen = new Set<string>();
  let duplicates = 0;

  if (lines.length === 0) return { entries, skipped, duplicates };

  let columns: (keyof RosterEntry | null)[] | null = null;
  let startIndex = 0;

  const firstCells = splitLine(lines[0]);
  if (isHeaderRow(firstCells)) {
    columns = firstCells.map((cell) => HEADER_ALIASES[cell.toLowerCase()] ?? null);
    startIndex = 1;
  }

  for (let i = startIndex; i < lines.length; i++) {
    const cells = splitLine(lines[i]);
    const lineNumber = i + 1;

    let email = "";
    let fullName: string | null = null;
    let externalId: string | null = null;

    if (columns) {
      columns.forEach((column, index) => {
        const value = cells[index] ?? "";
        if (column === "email") email = value;
        else if (column === "full_name") fullName = value || null;
        else if (column === "external_id") externalId = value || null;
      });
    } else {
      // Headerless: find the cell that looks like an address wherever it sits,
      // so "Ada Obi, ada@uni.edu" and "ada@uni.edu, Ada Obi" both work.
      const emailIndex = cells.findIndex((cell) => EMAIL_RE.test(cell));
      email = emailIndex >= 0 ? cells[emailIndex] : cells[0] ?? "";
      const rest = cells.filter((_, index) => index !== emailIndex);
      fullName = rest[0] || null;
      externalId = rest[1] || null;
    }

    email = email.trim().toLowerCase();

    if (!email) continue;
    if (!EMAIL_RE.test(email)) {
      skipped.push({ line: lineNumber, value: cells.join(", "), reason: "Not a valid email" });
      continue;
    }
    if (seen.has(email)) {
      duplicates++;
      continue;
    }

    seen.add(email);
    entries.push({
      email,
      full_name: fullName?.trim() || null,
      external_id: externalId?.trim() || null,
    });
  }

  return { entries, skipped, duplicates };
}
