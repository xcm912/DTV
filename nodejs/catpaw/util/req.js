'use strict';

const http = require('node:http');
const https = require('node:https');
const axios = require('axios');

module.exports = axios.create({
  httpAgent: new http.Agent({ keepAlive: true }),
  httpsAgent: new https.Agent({ keepAlive: true }),
});
