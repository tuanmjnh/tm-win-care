// Dependency-free self-check for the schema v2 Apps Script endpoint.
// Run: node app-scripts/selftest.js
"use strict";

const assert = require("assert");
const fs = require("fs");
const path = require("path");

const SCRIPT_PATH = path.join(__dirname, "Windows&OfficeLicenseManagement");
const SOURCE = fs.readFileSync(SCRIPT_PATH, "utf8").replace(/^\uFEFF/, "");

// ---------------------------------------------------------------------------
// In-memory Google Apps Script fakes
// ---------------------------------------------------------------------------

function columnIndex(letters) {
  let index = 0;
  for (let i = 0; i < letters.length; i++) {
    index = index * 26 + (letters.charCodeAt(i) - 64);
  }
  return index;
}

class FakeRange {
  constructor(sheet, row, column, numRows, numColumns) {
    this.sheet = sheet;
    this.row = row;
    this.column = column;
    this.numRows = numRows === undefined ? 1 : numRows;
    this.numColumns = numColumns === undefined ? 1 : numColumns;
  }

  read(row, column) {
    const line = this.sheet.cells[row - 1];
    if (!line) return "";
    const value = line[column - 1];
    return value === undefined || value === null ? "" : value;
  }

  write(row, column, value) {
    while (this.sheet.cells.length < row) this.sheet.cells.push([]);
    const line = this.sheet.cells[row - 1];
    while (line.length < column) line.push("");
    line[column - 1] = value;
  }

  getValue() {
    return this.read(this.row, this.column);
  }

  setValue(value) {
    this.write(this.row, this.column, value);
  }

  getValues() {
    const out = [];
    for (let r = 0; r < this.numRows; r++) {
      const line = [];
      for (let c = 0; c < this.numColumns; c++) {
        line.push(this.read(this.row + r, this.column + c));
      }
      out.push(line);
    }
    return out;
  }

  setValues(values) {
    for (let r = 0; r < values.length; r++) {
      for (let c = 0; c < values[r].length; c++) {
        this.write(this.row + r, this.column + c, values[r][c]);
      }
    }
  }
}

class FakeSheet {
  constructor(name) {
    this.name = name;
    this.cells = [];
    this.frozenRows = 0;
  }

  getLastRow() {
    for (let r = this.cells.length; r > 0; r--) {
      const line = this.cells[r - 1] || [];
      for (let c = 0; c < line.length; c++) {
        if (line[c] !== "" && line[c] !== null && line[c] !== undefined) return r;
      }
    }
    return 0;
  }

  getLastColumn() {
    let max = 0;
    for (let r = 0; r < this.cells.length; r++) {
      const line = this.cells[r] || [];
      for (let c = 0; c < line.length; c++) {
        if (line[c] !== "" && line[c] !== null && line[c] !== undefined) {
          if (c + 1 > max) max = c + 1;
        }
      }
    }
    return max;
  }

  getRange(row, column, numRows, numColumns) {
    if (typeof row === "string") {
      const match = /^([A-Z]+)([0-9]+)$/.exec(row);
      if (!match) throw new Error("Bad A1 notation: " + row);
      return new FakeRange(this, Number(match[2]), columnIndex(match[1]), 1, 1);
    }
    return new FakeRange(this, row, column, numRows, numColumns);
  }

  appendRow(values) {
    const target = this.getLastRow() + 1;
    this.getRange(target, 1, 1, values.length).setValues([values]);
  }

  setFrozenRows(count) {
    this.frozenRows = count;
  }

  // Test helper: returns all data rows (header excluded) as arrays.
  dataRows() {
    const out = [];
    for (let r = 2; r <= this.getLastRow(); r++) {
      out.push(this.getRange(r, 1, 1, this.getLastColumn()).getValues()[0]);
    }
    return out;
  }

  header() {
    return this.getRange(1, 1, 1, this.getLastColumn()).getValues()[0];
  }

  column(name) {
    const header = this.header();
    return header.indexOf(name);
  }

  cell(row, name) {
    return this.getRange(row, this.column(name) + 1).getValue();
  }
}

class FakeSpreadsheet {
  constructor() {
    this.sheets = [];
  }

  getSheetByName(name) {
    for (let i = 0; i < this.sheets.length; i++) {
      if (this.sheets[i].name === name) return this.sheets[i];
    }
    return null;
  }

  insertSheet(name) {
    const sheet = new FakeSheet(name);
    this.sheets.push(sheet);
    return sheet;
  }
}

function makeState() {
  return {
    properties: {},
    lockWaits: [],
    lockReleases: 0,
    lockThrows: false,
    lockHeld: false,
    flushes: 0,
    uuids: 0,
    lastOutput: null,
  };
}

function loadEndpoint(ss, state) {
  const SpreadsheetApp = {
    openByUrl(url) {
      assert.strictEqual(url, state.expectedUrl, "openByUrl must use the module-level SS_URL");
      return ss;
    },
    flush() {
      state.flushes += 1;
    },
  };
  const ContentService = {
    MimeType: { JSON: "application/json" },
    createTextOutput(content) {
      const output = {
        content: content,
        mimeType: "",
        setMimeType(type) {
          output.mimeType = type;
          return output;
        },
        getContent() {
          return output.content;
        },
      };
      state.lastOutput = output;
      return output;
    },
  };
  const PropertiesService = {
    getScriptProperties() {
      return {
        getProperty(name) {
          return Object.prototype.hasOwnProperty.call(state.properties, name)
            ? state.properties[name]
            : null;
        },
        setProperty(name, value) {
          state.properties[name] = value;
        },
      };
    },
  };
  const lock = {
    waitLock(ms) {
      state.lockWaits.push(ms);
      if (state.lockThrows) throw new Error("Timed out waiting for lock");
      state.lockHeld = true;
    },
    releaseLock() {
      state.lockReleases += 1;
      state.lockHeld = false;
    },
  };
  const LockService = {
    getScriptLock() {
      return lock;
    },
  };
  const Utilities = {
    getUuid() {
      state.uuids += 1;
      return "00000000-0000-4000-8000-" + String(state.uuids).padStart(12, "0");
    },
    formatDate(date, zone, format) {
      return date.toISOString();
    },
  };
  const Session = { getScriptTimeZone: () => "Asia/Ho_Chi_Minh" };
  const Logger = { log: () => {} };

  const factory = new Function(
    "SpreadsheetApp",
    "ContentService",
    "PropertiesService",
    "LockService",
    "Utilities",
    "Session",
    "Logger",
    SOURCE +
      "\n;return {" +
      "doPost: doPost," +
      "doGet: doGet," +
      "setupSchemaV2: setupSchemaV2," +
      "sanitizeCell_: sanitizeCell_," +
      "onFormSubmitHandler: onFormSubmitHandler," +
      "SCHEMA_V2: SCHEMA_V2" +
      "};",
  );
  return factory(
    SpreadsheetApp,
    ContentService,
    PropertiesService,
    LockService,
    Utilities,
    Session,
    Logger,
  );
}

// ---------------------------------------------------------------------------
// Fixtures and helpers
// ---------------------------------------------------------------------------

function makeEnv() {
  const ss = new FakeSpreadsheet();
  const tongKe = ss.insertSheet("Thong_Ke");
  tongKe.getRange("A1").setValue("ON");
  const state = makeState();
  state.expectedUrl =
    "https://docs.google.com/spreadsheets/d/1GsDhi-PbcJylNoSbZaXqtzF92ZCOe12LkASalCUdHQQ/edit";
  state.properties.TM_PIN = "2468";
  const api = loadEndpoint(ss, state);
  api.setupSchemaV2();
  return { ss, state, api };
}

function makePayload(overrides) {
  const payload = {
    schemaVersion: 2,
    requestId: "req-1",
    clientVersion: "1.3.0",
    secretPin: "2468",
    device: { deviceId: "dev-1", computerName: "PC-A" },
    scan: {
      scanId: "scan-1",
      scannedAt: "2026-12-10T09:31:00.0000000+07:00",
    },
    inventory: {
      windows: {
        ComputerName: "PC-A",
        Domain: "CORP",
        Manufacturer: "Dell Inc.",
        Model: "OptiPlex 7090",
        SystemUuid: "uuid-1",
        BaseboardManufacturer: "Dell Inc.",
        BaseboardModel: "0ABC12",
        BaseboardSerial: "BS-1",
        ProductName: "Windows 11 Pro",
        Version: "10.0.22631",
        Build: "22631",
        Architecture: "64-bit",
        LicenseStatus: 1,
        LicenseStatusText: "Licensed",
        LicenseChannel: "Retail",
        LicenseName: "Windows 11 Pro",
        LicenseDescription: "Windows Operating System",
        PartialProductKey: "ABCDE",
        Keys: [
          {
            KeySource: "InstalledRegistry",
            ProductName: "Win 11 Pro",
            Description: "Installed key",
            LicenseStatus: 1,
            PartialProductKey: "ABCDE",
            FullKeyAvailable: true,
            FullKey: "XXXXX-XXXXX-XXXXX-XXXXX-ABCDE",
            IsCurrentInstalledKey: true,
            MatchConfidence: "Exact",
            DetectionNotes: "matched active license",
          },
        ],
      },
      officeLicenses: [
        {
          OfficeLicenseName: "Office 16",
          OfficeLicenseDescription: "Office Professional Plus 2021",
          OfficeLicenseStatus: "---LICENSED---",
          OfficeErrorCode: "0",
          OfficePartialProductKey: "12345",
          OfficeSkuId: "sku-1",
          OfficeProductName: "Office Pro Plus 2021",
          OfficeProductId: "pid-1",
          FullKeyCandidate: "XXXXX-XXXXX-XXXXX-XXXXX-12345",
          FullKeySource: "OfficeRegistration",
          FullKeyMatchStatus: "Exact",
          OfficeInstallType: "Client",
          OfficeVersion: "16.0",
          OsppPath: "C:\\Program Files\\Microsoft Office\\Office16\\ospp.vbs",
        },
        {
          OfficeLicenseName: "Office 16",
          OfficeLicenseDescription: "Visio Professional 2021",
          OfficeLicenseStatus: "---LICENSED---",
          OfficeErrorCode: "0",
          OfficePartialProductKey: "67890",
          OfficeSkuId: "sku-2",
          OfficeProductName: "Visio Pro 2021",
          OfficeProductId: "pid-2",
          FullKeyCandidate: "",
          FullKeySource: "",
          FullKeyMatchStatus: "NoMatch",
          OfficeInstallType: "Client",
          OfficeVersion: "16.0",
          OsppPath: "",
        },
      ],
    },
    options: { updateDeviceRow: true, appendScanHistory: true, includeFullKeys: false },
  };
  return deepMerge(payload, overrides || {});
}

function deepMerge(base, patch) {
  if (!patch || typeof patch !== "object") return patch;
  const out = Array.isArray(base) ? base.slice() : Object.assign({}, base);
  Object.keys(patch).forEach((key) => {
    const value = patch[key];
    if (value && typeof value === "object" && !Array.isArray(value)) {
      out[key] = deepMerge(base && base[key] ? base[key] : {}, value);
    } else {
      out[key] = value;
    }
  });
  return out;
}

function post(api, payload) {
  const raw = typeof payload === "string" ? payload : JSON.stringify(payload);
  const output = api.doPost({ postData: { contents: raw } });
  assert.strictEqual(output.mimeType, "application/json", "every path must return JSON");
  return JSON.parse(output.getContent());
}

function countRows(ss, name) {
  return ss.getSheetByName(name).dataRows().length;
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

const tests = [];
function test(name, fn) {
  tests.push({ name, fn });
}

test("setupSchemaV2 creates exact headers and is idempotent", () => {
  const env = makeEnv();
  const expected = env.api.SCHEMA_V2;
  const names = ["Devices", "ScanHistory", "Licenses", "SyncEvents"];
  names.forEach((name) => {
    const sheet = env.ss.getSheetByName(name);
    assert.ok(sheet, name + " tab must exist");
    assert.deepStrictEqual(sheet.header(), expected[name], name + " headers must match the brief");
  });

  env.api.setupSchemaV2();
  names.forEach((name) => {
    const sheet = env.ss.getSheetByName(name);
    assert.strictEqual(sheet.getLastRow(), 1, name + " must still have exactly one header row");
    assert.deepStrictEqual(sheet.header(), expected[name], name + " headers must not be duplicated");
  });
});

test("first scan inserts device, history, licenses and a sync event", () => {
  const env = makeEnv();
  const response = post(env.api, makePayload());

  assert.strictEqual(response.status, "inserted");
  assert.strictEqual(response.deviceAction, "inserted");
  assert.strictEqual(response.schemaVersion, 2);
  assert.strictEqual(response.requestId, "req-1");
  assert.strictEqual(response.deviceId, "dev-1");

  const devices = env.ss.getSheetByName("Devices");
  assert.strictEqual(devices.dataRows().length, 1);
  assert.strictEqual(response.deviceRow, 2);
  const deviceRow = 2;
  assert.strictEqual(devices.cell(deviceRow, "Device_ID"), "dev-1");
  assert.strictEqual(devices.cell(deviceRow, "First_Seen_At"), "2026-12-10T09:31:00.0000000+07:00");
  assert.strictEqual(devices.cell(deviceRow, "Last_Seen_At"), "2026-12-10T09:31:00.0000000+07:00");
  assert.strictEqual(devices.cell(deviceRow, "Notes"), "");
  assert.strictEqual(devices.cell(deviceRow, "Windows_Partial_Key"), "ABCDE");
  assert.strictEqual(devices.cell(deviceRow, "Windows_License_Status"), "Licensed");
  assert.strictEqual(devices.cell(deviceRow, "Office_Installed"), "Yes");
  assert.strictEqual(devices.cell(deviceRow, "Office_Product_Summary"), "Office Pro Plus 2021, Visio Pro 2021");
  assert.strictEqual(devices.cell(deviceRow, "Inventory_Source"), "TM-WinCare");
  assert.strictEqual(devices.cell(deviceRow, "Last_Scan_ID"), "scan-1");
  assert.strictEqual(devices.cell(deviceRow, "Schema_Version"), 2);

  const history = env.ss.getSheetByName("ScanHistory");
  assert.strictEqual(history.dataRows().length, 1);
  assert.strictEqual(response.historyRow, 2);
  assert.strictEqual(history.cell(2, "Sync_Status"), "applied");
  assert.strictEqual(history.cell(2, "Hardware_Summary"), "Dell Inc. OptiPlex 7090 | Board: Dell Inc. 0ABC12 | Serial: BS-1");
  assert.strictEqual(history.cell(2, "Office_License_Count"), 2);

  const licenses = env.ss.getSheetByName("Licenses");
  assert.strictEqual(licenses.dataRows().length, 3, "1 Windows key + 2 Office records");
  assert.strictEqual(response.licenseRowsWritten, 3);
  assert.strictEqual(licenses.cell(2, "Platform"), "Windows");
  assert.strictEqual(licenses.cell(2, "License_Record_ID"), "scan-1:windows:1");
  assert.strictEqual(licenses.cell(3, "Platform"), "Office");
  assert.strictEqual(licenses.cell(3, "License_Record_ID"), "scan-1:office:1");
  assert.strictEqual(licenses.cell(3, "Full_Key_Available"), true);
  assert.strictEqual(licenses.cell(4, "Full_Key_Available"), false, "empty candidate means no full key");
  assert.strictEqual(licenses.cell(4, "Full_Key_Match_Status"), "NoMatch");
  assert.strictEqual(licenses.cell(2, "Key_Export_Consent"), false);

  const events = env.ss.getSheetByName("SyncEvents");
  assert.strictEqual(events.dataRows().length, 1);
  assert.strictEqual(events.cell(2, "Decision"), "inserted");
  assert.strictEqual(events.cell(2, "Row_Ref"), 2);
  assert.strictEqual(events.cell(2, "Error_Code"), "");
});

test("second scan updates the same row and preserves First_Seen_At and Notes", () => {
  const env = makeEnv();
  post(env.api, makePayload());

  const devices = env.ss.getSheetByName("Devices");
  devices.getRange(2, devices.column("Notes") + 1).setValue("kept by IT");

  const second = makePayload({
    requestId: "req-2",
    device: { computerName: "PC-A-RENAMED" },
    scan: { scanId: "scan-2", scannedAt: "2026-12-11T10:00:00.0000000+07:00" },
  });
  const response = post(env.api, second);

  assert.strictEqual(response.status, "updated");
  assert.strictEqual(response.deviceAction, "updated");
  assert.strictEqual(devices.dataRows().length, 1, "no duplicate device row");
  assert.strictEqual(devices.cell(2, "Computer_Name"), "PC-A-RENAMED");
  assert.strictEqual(devices.cell(2, "First_Seen_At"), "2026-12-10T09:31:00.0000000+07:00");
  assert.strictEqual(devices.cell(2, "Last_Seen_At"), "2026-12-11T10:00:00.0000000+07:00");
  assert.strictEqual(devices.cell(2, "Notes"), "kept by IT");
  assert.strictEqual(env.ss.getSheetByName("ScanHistory").dataRows().length, 2);

  const lastEvent = env.ss.getSheetByName("SyncEvents").dataRows().pop();
  assert.strictEqual(lastEvent[env.ss.getSheetByName("SyncEvents").column("Decision")], "updated");
});

test("duplicate device ids report a conflict, write history only, and never duplicate rows", () => {
  const env = makeEnv();
  post(env.api, makePayload());

  const devices = env.ss.getSheetByName("Devices");
  // Pre-seed a second row with the same Device_ID.
  devices.appendRow(devices.getRange(2, 1, 1, devices.getLastColumn()).getValues()[0]);
  assert.strictEqual(devices.dataRows().length, 2);
  const licensesBefore = countRows(env.ss, "Licenses");

  const response = post(
    env.api,
    makePayload({
      requestId: "req-conflict",
      scan: { scanId: "scan-conflict", scannedAt: "2026-12-12T08:00:00.0000000+07:00" },
    }),
  );

  assert.strictEqual(response.status, "conflict");
  assert.strictEqual(response.deviceAction, "conflict");
  assert.strictEqual(devices.dataRows().length, 2, "conflict writes no Devices row");
  assert.strictEqual(countRows(env.ss, "Licenses"), licensesBefore, "conflict writes no Licenses row");

  const history = env.ss.getSheetByName("ScanHistory");
  assert.strictEqual(history.dataRows().length, 2);
  assert.strictEqual(history.cell(history.getLastRow(), "Sync_Status"), "conflict");

  const events = env.ss.getSheetByName("SyncEvents");
  assert.strictEqual(events.cell(events.getLastRow(), "Decision"), "conflict");
});

test("wrong PIN or missing TM_PIN is refused with nothing written", () => {
  const env = makeEnv();
  const wrong = post(env.api, makePayload({ secretPin: "0000" }));
  assert.strictEqual(wrong.status, "error");
  assert.ok(/PIN/i.test(wrong.message), "message should mention the PIN");

  delete env.state.properties.TM_PIN;
  const unset = post(env.api, makePayload({ secretPin: "2468" }));
  assert.strictEqual(unset.status, "error");
  assert.ok(/TM_PIN|README/i.test(unset.message), "message should point at setup docs");

  ["Devices", "ScanHistory", "Licenses", "SyncEvents"].forEach((name) => {
    assert.strictEqual(countRows(env.ss, name), 0, name + " must stay empty");
  });
  assert.strictEqual(env.state.lockWaits.length, 0, "PIN is checked before the lock");
});

test("sanitizeCell_ neutralises formulas and leaves numbers alone", () => {
  const env = makeEnv();
  const sanitized = env.api.sanitizeCell_("=cmd|calc");
  assert.strictEqual(typeof sanitized, "string");
  assert.strictEqual(sanitized.charAt(0), "'");
  assert.strictEqual(env.api.sanitizeCell_(42), 42);
  assert.strictEqual(env.api.sanitizeCell_(true), true);
  assert.strictEqual(env.api.sanitizeCell_("plain"), "plain");
});

test("a deleted header returns an error naming it instead of throwing", () => {
  const env = makeEnv();
  const devices = env.ss.getSheetByName("Devices");
  devices.getRange(1, devices.column("Notes") + 1).setValue("");

  let response;
  assert.doesNotThrow(() => {
    response = post(env.api, makePayload());
  });
  assert.strictEqual(response.status, "error");
  assert.ok(
    response.message.indexOf("Missing header: Notes") !== -1,
    "unexpected message: " + response.message,
  );
  assert.strictEqual(countRows(env.ss, "Devices"), 0, "no partial device write");
  assert.strictEqual(countRows(env.ss, "ScanHistory"), 0, "no partial history write");
  assert.strictEqual(countRows(env.ss, "Licenses"), 0, "no partial license write");
});

test("legacy schemaVersion and missing fields are rejected", () => {
  const env = makeEnv();
  const legacy = post(env.api, makePayload({ schemaVersion: 1 }));
  assert.strictEqual(legacy.status, "error");
  assert.ok(/1\.3\.0/.test(legacy.message), "must tell the operator to update the client");

  const noName = post(env.api, makePayload({ device: { computerName: "  " } }));
  assert.strictEqual(noName.status, "invalid");
  assert.strictEqual(noName.field, "device.computerName");

  const noScan = post(env.api, makePayload({ scan: { scanId: "" } }));
  assert.strictEqual(noScan.status, "invalid");
  assert.strictEqual(noScan.field, "scan.scanId");

  ["Devices", "ScanHistory", "Licenses", "SyncEvents"].forEach((name) => {
    assert.strictEqual(countRows(env.ss, name), 0, name + " must stay empty");
  });
});

test("lock timeout returns status locked without releasing an unheld lock", () => {
  const env = makeEnv();
  env.state.lockThrows = true;
  const response = post(env.api, makePayload());
  assert.strictEqual(response.status, "locked");
  assert.strictEqual(env.state.lockWaits[0], 30000);
  assert.strictEqual(env.state.lockReleases, 0);
  assert.strictEqual(countRows(env.ss, "Devices"), 0);
});

test("responses never echo the PIN or a full key", () => {
  const env = makeEnv();
  const output = post(env.api, makePayload());
  const raw = JSON.stringify(output);
  assert.strictEqual(raw.indexOf("2468"), -1, "PIN must not be echoed");
  assert.strictEqual(raw.indexOf("XXXXX-XXXXX"), -1, "full/masked key must not be echoed");
  assert.strictEqual(raw.indexOf("12345"), -1, "masked key suffix must not be echoed");
});

// ---------------------------------------------------------------------------
// Runner
// ---------------------------------------------------------------------------

let passed = 0;
const failures = [];
tests.forEach((entry) => {
  try {
    entry.fn();
    passed += 1;
    console.log("ok   - " + entry.name);
  } catch (error) {
    failures.push({ name: entry.name, error });
    console.log("FAIL - " + entry.name);
    console.log("       " + (error && error.message ? error.message : String(error)));
  }
});

console.log("\n" + passed + "/" + tests.length + " tests passed");
if (failures.length > 0) {
  failures.forEach((failure) => {
    if (failure.error && failure.error.stack) {
      console.log("\n" + failure.name + "\n" + failure.error.stack);
    }
  });
  process.exit(1);
}
