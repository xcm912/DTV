'use strict';

const fs = require('node:fs');
const [root, readyFile, token] = process.argv.slice(2);
let app;
let failed = false;

function publish(state) {
  const temporary = readyFile + '.tmp';
  fs.writeFileSync(temporary, JSON.stringify(state));
  fs.renameSync(temporary, readyFile);
}

function logFailure(error) {
  try {
    fs.writeSync(2, 'CatPaw Node: ' + (error?.stack ?? error) + '\n');
  } catch {
    // The iOS host may not have a writable stderr.
  }
}

function fail(error) {
  logFailure(error);
  if (failed) return;
  failed = true;
  process.exitCode = 1;
  try {
    publish({ error: String(error?.message ?? error) });
  } catch (reportError) {
    logFailure(reportError);
  }
  if (app) void app.close().catch(logFailure);
}

async function start() {
  // An uncaught exception in embedded Node would otherwise exit the iOS app.
  process.setUncaughtExceptionCaptureCallback(fail);
  const { startManager } = require('./server.cjs');
  const manager = await startManager({ root, token });
  app = manager.app;
  if (failed) {
    await app.close();
    return;
  }
  publish({ origin: manager.origin, token: manager.token, node: process.version });
}

void start().catch(fail);
