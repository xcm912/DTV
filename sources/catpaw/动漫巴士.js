// 动漫巴士：含公共依赖的单文件版，保留 api(fastify) 接口。
// 2026-12-08：使用解析服务的原生备用线路，避免把优酷编号当成媒体 URL。

var XFr = Object.create;
var fV = Object.defineProperty;
var ZFr = Object.getOwnPropertyDescriptor;
var eqr = Object.getOwnPropertyNames;
var tqr = Object.getPrototypeOf;
var rqr = Object.prototype.hasOwnProperty;
var S = (t, e) => () => (e || t((e = {
  exports: {}
}).exports, e), e.exports);
var ui = (t, e) => {
  for (var r in e) fV(t, r, {
    get: e[r],
    enumerable: !0
  });
};
var Hft = (t, e, r, n) => {
  if (e && typeof e == "object" || typeof e == "function") for (let i of eqr(e)) !rqr.call(t, i) && i !== r && fV(t, i, {
    get: () => e[i],
    enumerable: !(n = ZFr(e, i)) || n.enumerable
  });
  return t;
};
var He = (t, e, r) => (r = t != null ? XFr(tqr(t)) : {}, Hft(e || !t || !t.__esModule ? fV(r, "default", {
  value: t,
  enumerable: !0
}) : r, t));
var zwt = S((iJi, Qwt) => {
  var Gwt = require("stream").Stream,
    qAn = require("util");
  Qwt.exports = gp;
  function gp() {
    this.source = null, this.dataSize = 0, this.maxDataSize = 1024 * 1024, this.pauseStream = !0, this._maxDataSizeExceeded = !1, this._released = !1, this._bufferedEvents = [];
  }
  qAn.inherits(gp, Gwt);
  gp.create = function (t, e) {
    var r = new this();
    e = e || {};
    for (var n in e) r[n] = e[n];
    r.source = t;
    var i = t.emit;
    return t.emit = function () {
      return r._handleEmit(arguments), i.apply(t, arguments);
    }, t.on("error", function () {}), r.pauseStream && t.pause(), r;
  };
  Object.defineProperty(gp.prototype, "readable", {
    configurable: !0,
    enumerable: !0,
    get: function () {
      return this.source.readable;
    }
  });
  gp.prototype.setEncoding = function () {
    return this.source.setEncoding.apply(this.source, arguments);
  };
  gp.prototype.resume = function () {
    this._released || this.release(), this.source.resume();
  };
  gp.prototype.pause = function () {
    this.source.pause();
  };
  gp.prototype.release = function () {
    this._released = !0, this._bufferedEvents.forEach(function (t) {
      this.emit.apply(this, t);
    }.bind(this)), this._bufferedEvents = [];
  };
  gp.prototype.pipe = function () {
    var t = Gwt.prototype.pipe.apply(this, arguments);
    return this.resume(), t;
  };
  gp.prototype._handleEmit = function (t) {
    if (this._released) {
      this.emit.apply(this, t);
      return;
    }
    t[0] === "data" && (this.dataSize += t[1].length, this._checkIfMaxDataSizeExceeded()), this._bufferedEvents.push(t);
  };
  gp.prototype._checkIfMaxDataSizeExceeded = function () {
    if (!this._maxDataSizeExceeded && !(this.dataSize <= this.maxDataSize)) {
      this._maxDataSizeExceeded = !0;
      var t = "DelayedStream#maxDataSize of " + this.maxDataSize + " bytes exceeded.";
      this.emit("error", new Error(t));
    }
  };
});
var Jwt = S((sJi, Wwt) => {
  var jAn = require("util"),
    Kwt = require("stream").Stream,
    Ywt = zwt();
  Wwt.exports = ha;
  function ha() {
    this.writable = !1, this.readable = !0, this.dataSize = 0, this.maxDataSize = 2 * 1024 * 1024, this.pauseStreams = !0, this._released = !1, this._streams = [], this._currentStream = null, this._insideLoop = !1, this._pendingNext = !1;
  }
  jAn.inherits(ha, Kwt);
  ha.create = function (t) {
    var e = new this();
    t = t || {};
    for (var r in t) e[r] = t[r];
    return e;
  };
  ha.isStreamLike = function (t) {
    return typeof t != "function" && typeof t != "string" && typeof t != "boolean" && typeof t != "number" && !Buffer.isBuffer(t);
  };
  ha.prototype.append = function (t) {
    var e = ha.isStreamLike(t);
    if (e) {
      if (!(t instanceof Ywt)) {
        var r = Ywt.create(t, {
          maxDataSize: 1 / 0,
          pauseStream: this.pauseStreams
        });
        t.on("data", this._checkDataSize.bind(this)), t = r;
      }
      this._handleErrors(t), this.pauseStreams && t.pause();
    }
    return this._streams.push(t), this;
  };
  ha.prototype.pipe = function (t, e) {
    return Kwt.prototype.pipe.call(this, t, e), this.resume(), t;
  };
  ha.prototype._getNext = function () {
    if (this._currentStream = null, this._insideLoop) {
      this._pendingNext = !0;
      return;
    }
    this._insideLoop = !0;
    try {
      do this._pendingNext = !1, this._realGetNext(); while (this._pendingNext);
    } finally {
      this._insideLoop = !1;
    }
  };
  ha.prototype._realGetNext = function () {
    var t = this._streams.shift();
    if (typeof t > "u") {
      this.end();
      return;
    }
    if (typeof t != "function") {
      this._pipeNext(t);
      return;
    }
    var e = t;
    e(function (r) {
      var n = ha.isStreamLike(r);
      n && (r.on("data", this._checkDataSize.bind(this)), this._handleErrors(r)), this._pipeNext(r);
    }.bind(this));
  };
  ha.prototype._pipeNext = function (t) {
    this._currentStream = t;
    var e = ha.isStreamLike(t);
    if (e) {
      t.on("end", this._getNext.bind(this)), t.pipe(this, {
        end: !1
      });
      return;
    }
    var r = t;
    this.write(r), this._getNext();
  };
  ha.prototype._handleErrors = function (t) {
    var e = this;
    t.on("error", function (r) {
      e._emitError(r);
    });
  };
  ha.prototype.write = function (t) {
    this.emit("data", t);
  };
  ha.prototype.pause = function () {
    this.pauseStreams && (this.pauseStreams && this._currentStream && typeof this._currentStream.pause == "function" && this._currentStream.pause(), this.emit("pause"));
  };
  ha.prototype.resume = function () {
    this._released || (this._released = !0, this.writable = !0, this._getNext()), this.pauseStreams && this._currentStream && typeof this._currentStream.resume == "function" && this._currentStream.resume(), this.emit("resume");
  };
  ha.prototype.end = function () {
    this._reset(), this.emit("end");
  };
  ha.prototype.destroy = function () {
    this._reset(), this.emit("close");
  };
  ha.prototype._reset = function () {
    this.writable = !1, this._streams = [], this._currentStream = null;
  };
  ha.prototype._checkDataSize = function () {
    if (this._updateDataSize(), !(this.dataSize <= this.maxDataSize)) {
      var t = "DelayedStream#maxDataSize of " + this.maxDataSize + " bytes exceeded.";
      this._emitError(new Error(t));
    }
  };
  ha.prototype._updateDataSize = function () {
    this.dataSize = 0;
    var t = this;
    this._streams.forEach(function (e) {
      e.dataSize && (t.dataSize += e.dataSize);
    }), this._currentStream && this._currentStream.dataSize && (this.dataSize += this._currentStream.dataSize);
  };
  ha.prototype._emitError = function (t) {
    this._reset(), this.emit("error", t);
  };
});
var Xwt = S((aJi, HAn) => {
  HAn.exports = {
    "application/1d-interleaved-parityfec": {
      source: "iana"
    },
    "application/3gpdash-qoe-report+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/3gpp-ims+xml": {
      source: "iana",
      compressible: !0
    },
    "application/3gpphal+json": {
      source: "iana",
      compressible: !0
    },
    "application/3gpphalforms+json": {
      source: "iana",
      compressible: !0
    },
    "application/a2l": {
      source: "iana"
    },
    "application/ace+cbor": {
      source: "iana"
    },
    "application/activemessage": {
      source: "iana"
    },
    "application/activity+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-costmap+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-costmapfilter+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-directory+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-endpointcost+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-endpointcostparams+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-endpointprop+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-endpointpropparams+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-error+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-networkmap+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-networkmapfilter+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-updatestreamcontrol+json": {
      source: "iana",
      compressible: !0
    },
    "application/alto-updatestreamparams+json": {
      source: "iana",
      compressible: !0
    },
    "application/aml": {
      source: "iana"
    },
    "application/andrew-inset": {
      source: "iana",
      extensions: ["ez"]
    },
    "application/applefile": {
      source: "iana"
    },
    "application/applixware": {
      source: "apache",
      extensions: ["aw"]
    },
    "application/at+jwt": {
      source: "iana"
    },
    "application/atf": {
      source: "iana"
    },
    "application/atfx": {
      source: "iana"
    },
    "application/atom+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["atom"]
    },
    "application/atomcat+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["atomcat"]
    },
    "application/atomdeleted+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["atomdeleted"]
    },
    "application/atomicmail": {
      source: "iana"
    },
    "application/atomsvc+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["atomsvc"]
    },
    "application/atsc-dwd+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["dwd"]
    },
    "application/atsc-dynamic-event-message": {
      source: "iana"
    },
    "application/atsc-held+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["held"]
    },
    "application/atsc-rdt+json": {
      source: "iana",
      compressible: !0
    },
    "application/atsc-rsat+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["rsat"]
    },
    "application/atxml": {
      source: "iana"
    },
    "application/auth-policy+xml": {
      source: "iana",
      compressible: !0
    },
    "application/bacnet-xdd+zip": {
      source: "iana",
      compressible: !1
    },
    "application/batch-smtp": {
      source: "iana"
    },
    "application/bdoc": {
      compressible: !1,
      extensions: ["bdoc"]
    },
    "application/beep+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/calendar+json": {
      source: "iana",
      compressible: !0
    },
    "application/calendar+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xcs"]
    },
    "application/call-completion": {
      source: "iana"
    },
    "application/cals-1840": {
      source: "iana"
    },
    "application/captive+json": {
      source: "iana",
      compressible: !0
    },
    "application/cbor": {
      source: "iana"
    },
    "application/cbor-seq": {
      source: "iana"
    },
    "application/cccex": {
      source: "iana"
    },
    "application/ccmp+xml": {
      source: "iana",
      compressible: !0
    },
    "application/ccxml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["ccxml"]
    },
    "application/cdfx+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["cdfx"]
    },
    "application/cdmi-capability": {
      source: "iana",
      extensions: ["cdmia"]
    },
    "application/cdmi-container": {
      source: "iana",
      extensions: ["cdmic"]
    },
    "application/cdmi-domain": {
      source: "iana",
      extensions: ["cdmid"]
    },
    "application/cdmi-object": {
      source: "iana",
      extensions: ["cdmio"]
    },
    "application/cdmi-queue": {
      source: "iana",
      extensions: ["cdmiq"]
    },
    "application/cdni": {
      source: "iana"
    },
    "application/cea": {
      source: "iana"
    },
    "application/cea-2018+xml": {
      source: "iana",
      compressible: !0
    },
    "application/cellml+xml": {
      source: "iana",
      compressible: !0
    },
    "application/cfw": {
      source: "iana"
    },
    "application/city+json": {
      source: "iana",
      compressible: !0
    },
    "application/clr": {
      source: "iana"
    },
    "application/clue+xml": {
      source: "iana",
      compressible: !0
    },
    "application/clue_info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/cms": {
      source: "iana"
    },
    "application/cnrp+xml": {
      source: "iana",
      compressible: !0
    },
    "application/coap-group+json": {
      source: "iana",
      compressible: !0
    },
    "application/coap-payload": {
      source: "iana"
    },
    "application/commonground": {
      source: "iana"
    },
    "application/conference-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/cose": {
      source: "iana"
    },
    "application/cose-key": {
      source: "iana"
    },
    "application/cose-key-set": {
      source: "iana"
    },
    "application/cpl+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["cpl"]
    },
    "application/csrattrs": {
      source: "iana"
    },
    "application/csta+xml": {
      source: "iana",
      compressible: !0
    },
    "application/cstadata+xml": {
      source: "iana",
      compressible: !0
    },
    "application/csvm+json": {
      source: "iana",
      compressible: !0
    },
    "application/cu-seeme": {
      source: "apache",
      extensions: ["cu"]
    },
    "application/cwt": {
      source: "iana"
    },
    "application/cybercash": {
      source: "iana"
    },
    "application/dart": {
      compressible: !0
    },
    "application/dash+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mpd"]
    },
    "application/dash-patch+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mpp"]
    },
    "application/dashdelta": {
      source: "iana"
    },
    "application/davmount+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["davmount"]
    },
    "application/dca-rft": {
      source: "iana"
    },
    "application/dcd": {
      source: "iana"
    },
    "application/dec-dx": {
      source: "iana"
    },
    "application/dialog-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/dicom": {
      source: "iana"
    },
    "application/dicom+json": {
      source: "iana",
      compressible: !0
    },
    "application/dicom+xml": {
      source: "iana",
      compressible: !0
    },
    "application/dii": {
      source: "iana"
    },
    "application/dit": {
      source: "iana"
    },
    "application/dns": {
      source: "iana"
    },
    "application/dns+json": {
      source: "iana",
      compressible: !0
    },
    "application/dns-message": {
      source: "iana"
    },
    "application/docbook+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["dbk"]
    },
    "application/dots+cbor": {
      source: "iana"
    },
    "application/dskpp+xml": {
      source: "iana",
      compressible: !0
    },
    "application/dssc+der": {
      source: "iana",
      extensions: ["dssc"]
    },
    "application/dssc+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xdssc"]
    },
    "application/dvcs": {
      source: "iana"
    },
    "application/ecmascript": {
      source: "iana",
      compressible: !0,
      extensions: ["es", "ecma"]
    },
    "application/edi-consent": {
      source: "iana"
    },
    "application/edi-x12": {
      source: "iana",
      compressible: !1
    },
    "application/edifact": {
      source: "iana",
      compressible: !1
    },
    "application/efi": {
      source: "iana"
    },
    "application/elm+json": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/elm+xml": {
      source: "iana",
      compressible: !0
    },
    "application/emergencycalldata.cap+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/emergencycalldata.comment+xml": {
      source: "iana",
      compressible: !0
    },
    "application/emergencycalldata.control+xml": {
      source: "iana",
      compressible: !0
    },
    "application/emergencycalldata.deviceinfo+xml": {
      source: "iana",
      compressible: !0
    },
    "application/emergencycalldata.ecall.msd": {
      source: "iana"
    },
    "application/emergencycalldata.providerinfo+xml": {
      source: "iana",
      compressible: !0
    },
    "application/emergencycalldata.serviceinfo+xml": {
      source: "iana",
      compressible: !0
    },
    "application/emergencycalldata.subscriberinfo+xml": {
      source: "iana",
      compressible: !0
    },
    "application/emergencycalldata.veds+xml": {
      source: "iana",
      compressible: !0
    },
    "application/emma+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["emma"]
    },
    "application/emotionml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["emotionml"]
    },
    "application/encaprtp": {
      source: "iana"
    },
    "application/epp+xml": {
      source: "iana",
      compressible: !0
    },
    "application/epub+zip": {
      source: "iana",
      compressible: !1,
      extensions: ["epub"]
    },
    "application/eshop": {
      source: "iana"
    },
    "application/exi": {
      source: "iana",
      extensions: ["exi"]
    },
    "application/expect-ct-report+json": {
      source: "iana",
      compressible: !0
    },
    "application/express": {
      source: "iana",
      extensions: ["exp"]
    },
    "application/fastinfoset": {
      source: "iana"
    },
    "application/fastsoap": {
      source: "iana"
    },
    "application/fdt+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["fdt"]
    },
    "application/fhir+json": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/fhir+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/fido.trusted-apps+json": {
      compressible: !0
    },
    "application/fits": {
      source: "iana"
    },
    "application/flexfec": {
      source: "iana"
    },
    "application/font-sfnt": {
      source: "iana"
    },
    "application/font-tdpfr": {
      source: "iana",
      extensions: ["pfr"]
    },
    "application/font-woff": {
      source: "iana",
      compressible: !1
    },
    "application/framework-attributes+xml": {
      source: "iana",
      compressible: !0
    },
    "application/geo+json": {
      source: "iana",
      compressible: !0,
      extensions: ["geojson"]
    },
    "application/geo+json-seq": {
      source: "iana"
    },
    "application/geopackage+sqlite3": {
      source: "iana"
    },
    "application/geoxacml+xml": {
      source: "iana",
      compressible: !0
    },
    "application/gltf-buffer": {
      source: "iana"
    },
    "application/gml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["gml"]
    },
    "application/gpx+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["gpx"]
    },
    "application/gxf": {
      source: "apache",
      extensions: ["gxf"]
    },
    "application/gzip": {
      source: "iana",
      compressible: !1,
      extensions: ["gz"]
    },
    "application/h224": {
      source: "iana"
    },
    "application/held+xml": {
      source: "iana",
      compressible: !0
    },
    "application/hjson": {
      extensions: ["hjson"]
    },
    "application/http": {
      source: "iana"
    },
    "application/hyperstudio": {
      source: "iana",
      extensions: ["stk"]
    },
    "application/ibe-key-request+xml": {
      source: "iana",
      compressible: !0
    },
    "application/ibe-pkg-reply+xml": {
      source: "iana",
      compressible: !0
    },
    "application/ibe-pp-data": {
      source: "iana"
    },
    "application/iges": {
      source: "iana"
    },
    "application/im-iscomposing+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/index": {
      source: "iana"
    },
    "application/index.cmd": {
      source: "iana"
    },
    "application/index.obj": {
      source: "iana"
    },
    "application/index.response": {
      source: "iana"
    },
    "application/index.vnd": {
      source: "iana"
    },
    "application/inkml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["ink", "inkml"]
    },
    "application/iotp": {
      source: "iana"
    },
    "application/ipfix": {
      source: "iana",
      extensions: ["ipfix"]
    },
    "application/ipp": {
      source: "iana"
    },
    "application/isup": {
      source: "iana"
    },
    "application/its+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["its"]
    },
    "application/java-archive": {
      source: "apache",
      compressible: !1,
      extensions: ["jar", "war", "ear"]
    },
    "application/java-serialized-object": {
      source: "apache",
      compressible: !1,
      extensions: ["ser"]
    },
    "application/java-vm": {
      source: "apache",
      compressible: !1,
      extensions: ["class"]
    },
    "application/javascript": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0,
      extensions: ["js", "mjs"]
    },
    "application/jf2feed+json": {
      source: "iana",
      compressible: !0
    },
    "application/jose": {
      source: "iana"
    },
    "application/jose+json": {
      source: "iana",
      compressible: !0
    },
    "application/jrd+json": {
      source: "iana",
      compressible: !0
    },
    "application/jscalendar+json": {
      source: "iana",
      compressible: !0
    },
    "application/json": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0,
      extensions: ["json", "map"]
    },
    "application/json-patch+json": {
      source: "iana",
      compressible: !0
    },
    "application/json-seq": {
      source: "iana"
    },
    "application/json5": {
      extensions: ["json5"]
    },
    "application/jsonml+json": {
      source: "apache",
      compressible: !0,
      extensions: ["jsonml"]
    },
    "application/jwk+json": {
      source: "iana",
      compressible: !0
    },
    "application/jwk-set+json": {
      source: "iana",
      compressible: !0
    },
    "application/jwt": {
      source: "iana"
    },
    "application/kpml-request+xml": {
      source: "iana",
      compressible: !0
    },
    "application/kpml-response+xml": {
      source: "iana",
      compressible: !0
    },
    "application/ld+json": {
      source: "iana",
      compressible: !0,
      extensions: ["jsonld"]
    },
    "application/lgr+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["lgr"]
    },
    "application/link-format": {
      source: "iana"
    },
    "application/load-control+xml": {
      source: "iana",
      compressible: !0
    },
    "application/lost+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["lostxml"]
    },
    "application/lostsync+xml": {
      source: "iana",
      compressible: !0
    },
    "application/lpf+zip": {
      source: "iana",
      compressible: !1
    },
    "application/lxf": {
      source: "iana"
    },
    "application/mac-binhex40": {
      source: "iana",
      extensions: ["hqx"]
    },
    "application/mac-compactpro": {
      source: "apache",
      extensions: ["cpt"]
    },
    "application/macwriteii": {
      source: "iana"
    },
    "application/mads+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mads"]
    },
    "application/manifest+json": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0,
      extensions: ["webmanifest"]
    },
    "application/marc": {
      source: "iana",
      extensions: ["mrc"]
    },
    "application/marcxml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mrcx"]
    },
    "application/mathematica": {
      source: "iana",
      extensions: ["ma", "nb", "mb"]
    },
    "application/mathml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mathml"]
    },
    "application/mathml-content+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mathml-presentation+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-associated-procedure-description+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-deregister+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-envelope+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-msk+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-msk-response+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-protection-description+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-reception-report+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-register+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-register-response+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-schedule+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbms-user-service-description+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mbox": {
      source: "iana",
      extensions: ["mbox"]
    },
    "application/media-policy-dataset+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mpf"]
    },
    "application/media_control+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mediaservercontrol+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mscml"]
    },
    "application/merge-patch+json": {
      source: "iana",
      compressible: !0
    },
    "application/metalink+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["metalink"]
    },
    "application/metalink4+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["meta4"]
    },
    "application/mets+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mets"]
    },
    "application/mf4": {
      source: "iana"
    },
    "application/mikey": {
      source: "iana"
    },
    "application/mipc": {
      source: "iana"
    },
    "application/missing-blocks+cbor-seq": {
      source: "iana"
    },
    "application/mmt-aei+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["maei"]
    },
    "application/mmt-usd+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["musd"]
    },
    "application/mods+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mods"]
    },
    "application/moss-keys": {
      source: "iana"
    },
    "application/moss-signature": {
      source: "iana"
    },
    "application/mosskey-data": {
      source: "iana"
    },
    "application/mosskey-request": {
      source: "iana"
    },
    "application/mp21": {
      source: "iana",
      extensions: ["m21", "mp21"]
    },
    "application/mp4": {
      source: "iana",
      extensions: ["mp4s", "m4p"]
    },
    "application/mpeg4-generic": {
      source: "iana"
    },
    "application/mpeg4-iod": {
      source: "iana"
    },
    "application/mpeg4-iod-xmt": {
      source: "iana"
    },
    "application/mrb-consumer+xml": {
      source: "iana",
      compressible: !0
    },
    "application/mrb-publish+xml": {
      source: "iana",
      compressible: !0
    },
    "application/msc-ivr+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/msc-mixer+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/msword": {
      source: "iana",
      compressible: !1,
      extensions: ["doc", "dot"]
    },
    "application/mud+json": {
      source: "iana",
      compressible: !0
    },
    "application/multipart-core": {
      source: "iana"
    },
    "application/mxf": {
      source: "iana",
      extensions: ["mxf"]
    },
    "application/n-quads": {
      source: "iana",
      extensions: ["nq"]
    },
    "application/n-triples": {
      source: "iana",
      extensions: ["nt"]
    },
    "application/nasdata": {
      source: "iana"
    },
    "application/news-checkgroups": {
      source: "iana",
      charset: "US-ASCII"
    },
    "application/news-groupinfo": {
      source: "iana",
      charset: "US-ASCII"
    },
    "application/news-transmission": {
      source: "iana"
    },
    "application/nlsml+xml": {
      source: "iana",
      compressible: !0
    },
    "application/node": {
      source: "iana",
      extensions: ["cjs"]
    },
    "application/nss": {
      source: "iana"
    },
    "application/oauth-authz-req+jwt": {
      source: "iana"
    },
    "application/oblivious-dns-message": {
      source: "iana"
    },
    "application/ocsp-request": {
      source: "iana"
    },
    "application/ocsp-response": {
      source: "iana"
    },
    "application/octet-stream": {
      source: "iana",
      compressible: !1,
      extensions: ["bin", "dms", "lrf", "mar", "so", "dist", "distz", "pkg", "bpk", "dump", "elc", "deploy", "exe", "dll", "deb", "dmg", "iso", "img", "msi", "msp", "msm", "buffer"]
    },
    "application/oda": {
      source: "iana",
      extensions: ["oda"]
    },
    "application/odm+xml": {
      source: "iana",
      compressible: !0
    },
    "application/odx": {
      source: "iana"
    },
    "application/oebps-package+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["opf"]
    },
    "application/ogg": {
      source: "iana",
      compressible: !1,
      extensions: ["ogx"]
    },
    "application/omdoc+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["omdoc"]
    },
    "application/onenote": {
      source: "apache",
      extensions: ["onetoc", "onetoc2", "onetmp", "onepkg"]
    },
    "application/opc-nodeset+xml": {
      source: "iana",
      compressible: !0
    },
    "application/oscore": {
      source: "iana"
    },
    "application/oxps": {
      source: "iana",
      extensions: ["oxps"]
    },
    "application/p21": {
      source: "iana"
    },
    "application/p21+zip": {
      source: "iana",
      compressible: !1
    },
    "application/p2p-overlay+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["relo"]
    },
    "application/parityfec": {
      source: "iana"
    },
    "application/passport": {
      source: "iana"
    },
    "application/patch-ops-error+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xer"]
    },
    "application/pdf": {
      source: "iana",
      compressible: !1,
      extensions: ["pdf"]
    },
    "application/pdx": {
      source: "iana"
    },
    "application/pem-certificate-chain": {
      source: "iana"
    },
    "application/pgp-encrypted": {
      source: "iana",
      compressible: !1,
      extensions: ["pgp"]
    },
    "application/pgp-keys": {
      source: "iana",
      extensions: ["asc"]
    },
    "application/pgp-signature": {
      source: "iana",
      extensions: ["asc", "sig"]
    },
    "application/pics-rules": {
      source: "apache",
      extensions: ["prf"]
    },
    "application/pidf+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/pidf-diff+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/pkcs10": {
      source: "iana",
      extensions: ["p10"]
    },
    "application/pkcs12": {
      source: "iana"
    },
    "application/pkcs7-mime": {
      source: "iana",
      extensions: ["p7m", "p7c"]
    },
    "application/pkcs7-signature": {
      source: "iana",
      extensions: ["p7s"]
    },
    "application/pkcs8": {
      source: "iana",
      extensions: ["p8"]
    },
    "application/pkcs8-encrypted": {
      source: "iana"
    },
    "application/pkix-attr-cert": {
      source: "iana",
      extensions: ["ac"]
    },
    "application/pkix-cert": {
      source: "iana",
      extensions: ["cer"]
    },
    "application/pkix-crl": {
      source: "iana",
      extensions: ["crl"]
    },
    "application/pkix-pkipath": {
      source: "iana",
      extensions: ["pkipath"]
    },
    "application/pkixcmp": {
      source: "iana",
      extensions: ["pki"]
    },
    "application/pls+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["pls"]
    },
    "application/poc-settings+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/postscript": {
      source: "iana",
      compressible: !0,
      extensions: ["ai", "eps", "ps"]
    },
    "application/ppsp-tracker+json": {
      source: "iana",
      compressible: !0
    },
    "application/problem+json": {
      source: "iana",
      compressible: !0
    },
    "application/problem+xml": {
      source: "iana",
      compressible: !0
    },
    "application/provenance+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["provx"]
    },
    "application/prs.alvestrand.titrax-sheet": {
      source: "iana"
    },
    "application/prs.cww": {
      source: "iana",
      extensions: ["cww"]
    },
    "application/prs.cyn": {
      source: "iana",
      charset: "7-BIT"
    },
    "application/prs.hpub+zip": {
      source: "iana",
      compressible: !1
    },
    "application/prs.nprend": {
      source: "iana"
    },
    "application/prs.plucker": {
      source: "iana"
    },
    "application/prs.rdf-xml-crypt": {
      source: "iana"
    },
    "application/prs.xsf+xml": {
      source: "iana",
      compressible: !0
    },
    "application/pskc+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["pskcxml"]
    },
    "application/pvd+json": {
      source: "iana",
      compressible: !0
    },
    "application/qsig": {
      source: "iana"
    },
    "application/raml+yaml": {
      compressible: !0,
      extensions: ["raml"]
    },
    "application/raptorfec": {
      source: "iana"
    },
    "application/rdap+json": {
      source: "iana",
      compressible: !0
    },
    "application/rdf+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["rdf", "owl"]
    },
    "application/reginfo+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["rif"]
    },
    "application/relax-ng-compact-syntax": {
      source: "iana",
      extensions: ["rnc"]
    },
    "application/remote-printing": {
      source: "iana"
    },
    "application/reputon+json": {
      source: "iana",
      compressible: !0
    },
    "application/resource-lists+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["rl"]
    },
    "application/resource-lists-diff+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["rld"]
    },
    "application/rfc+xml": {
      source: "iana",
      compressible: !0
    },
    "application/riscos": {
      source: "iana"
    },
    "application/rlmi+xml": {
      source: "iana",
      compressible: !0
    },
    "application/rls-services+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["rs"]
    },
    "application/route-apd+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["rapd"]
    },
    "application/route-s-tsid+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["sls"]
    },
    "application/route-usd+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["rusd"]
    },
    "application/rpki-ghostbusters": {
      source: "iana",
      extensions: ["gbr"]
    },
    "application/rpki-manifest": {
      source: "iana",
      extensions: ["mft"]
    },
    "application/rpki-publication": {
      source: "iana"
    },
    "application/rpki-roa": {
      source: "iana",
      extensions: ["roa"]
    },
    "application/rpki-updown": {
      source: "iana"
    },
    "application/rsd+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["rsd"]
    },
    "application/rss+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["rss"]
    },
    "application/rtf": {
      source: "iana",
      compressible: !0,
      extensions: ["rtf"]
    },
    "application/rtploopback": {
      source: "iana"
    },
    "application/rtx": {
      source: "iana"
    },
    "application/samlassertion+xml": {
      source: "iana",
      compressible: !0
    },
    "application/samlmetadata+xml": {
      source: "iana",
      compressible: !0
    },
    "application/sarif+json": {
      source: "iana",
      compressible: !0
    },
    "application/sarif-external-properties+json": {
      source: "iana",
      compressible: !0
    },
    "application/sbe": {
      source: "iana"
    },
    "application/sbml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["sbml"]
    },
    "application/scaip+xml": {
      source: "iana",
      compressible: !0
    },
    "application/scim+json": {
      source: "iana",
      compressible: !0
    },
    "application/scvp-cv-request": {
      source: "iana",
      extensions: ["scq"]
    },
    "application/scvp-cv-response": {
      source: "iana",
      extensions: ["scs"]
    },
    "application/scvp-vp-request": {
      source: "iana",
      extensions: ["spq"]
    },
    "application/scvp-vp-response": {
      source: "iana",
      extensions: ["spp"]
    },
    "application/sdp": {
      source: "iana",
      extensions: ["sdp"]
    },
    "application/secevent+jwt": {
      source: "iana"
    },
    "application/senml+cbor": {
      source: "iana"
    },
    "application/senml+json": {
      source: "iana",
      compressible: !0
    },
    "application/senml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["senmlx"]
    },
    "application/senml-etch+cbor": {
      source: "iana"
    },
    "application/senml-etch+json": {
      source: "iana",
      compressible: !0
    },
    "application/senml-exi": {
      source: "iana"
    },
    "application/sensml+cbor": {
      source: "iana"
    },
    "application/sensml+json": {
      source: "iana",
      compressible: !0
    },
    "application/sensml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["sensmlx"]
    },
    "application/sensml-exi": {
      source: "iana"
    },
    "application/sep+xml": {
      source: "iana",
      compressible: !0
    },
    "application/sep-exi": {
      source: "iana"
    },
    "application/session-info": {
      source: "iana"
    },
    "application/set-payment": {
      source: "iana"
    },
    "application/set-payment-initiation": {
      source: "iana",
      extensions: ["setpay"]
    },
    "application/set-registration": {
      source: "iana"
    },
    "application/set-registration-initiation": {
      source: "iana",
      extensions: ["setreg"]
    },
    "application/sgml": {
      source: "iana"
    },
    "application/sgml-open-catalog": {
      source: "iana"
    },
    "application/shf+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["shf"]
    },
    "application/sieve": {
      source: "iana",
      extensions: ["siv", "sieve"]
    },
    "application/simple-filter+xml": {
      source: "iana",
      compressible: !0
    },
    "application/simple-message-summary": {
      source: "iana"
    },
    "application/simplesymbolcontainer": {
      source: "iana"
    },
    "application/sipc": {
      source: "iana"
    },
    "application/slate": {
      source: "iana"
    },
    "application/smil": {
      source: "iana"
    },
    "application/smil+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["smi", "smil"]
    },
    "application/smpte336m": {
      source: "iana"
    },
    "application/soap+fastinfoset": {
      source: "iana"
    },
    "application/soap+xml": {
      source: "iana",
      compressible: !0
    },
    "application/sparql-query": {
      source: "iana",
      extensions: ["rq"]
    },
    "application/sparql-results+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["srx"]
    },
    "application/spdx+json": {
      source: "iana",
      compressible: !0
    },
    "application/spirits-event+xml": {
      source: "iana",
      compressible: !0
    },
    "application/sql": {
      source: "iana"
    },
    "application/srgs": {
      source: "iana",
      extensions: ["gram"]
    },
    "application/srgs+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["grxml"]
    },
    "application/sru+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["sru"]
    },
    "application/ssdl+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["ssdl"]
    },
    "application/ssml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["ssml"]
    },
    "application/stix+json": {
      source: "iana",
      compressible: !0
    },
    "application/swid+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["swidtag"]
    },
    "application/tamp-apex-update": {
      source: "iana"
    },
    "application/tamp-apex-update-confirm": {
      source: "iana"
    },
    "application/tamp-community-update": {
      source: "iana"
    },
    "application/tamp-community-update-confirm": {
      source: "iana"
    },
    "application/tamp-error": {
      source: "iana"
    },
    "application/tamp-sequence-adjust": {
      source: "iana"
    },
    "application/tamp-sequence-adjust-confirm": {
      source: "iana"
    },
    "application/tamp-status-query": {
      source: "iana"
    },
    "application/tamp-status-response": {
      source: "iana"
    },
    "application/tamp-update": {
      source: "iana"
    },
    "application/tamp-update-confirm": {
      source: "iana"
    },
    "application/tar": {
      compressible: !0
    },
    "application/taxii+json": {
      source: "iana",
      compressible: !0
    },
    "application/td+json": {
      source: "iana",
      compressible: !0
    },
    "application/tei+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["tei", "teicorpus"]
    },
    "application/tetra_isi": {
      source: "iana"
    },
    "application/thraud+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["tfi"]
    },
    "application/timestamp-query": {
      source: "iana"
    },
    "application/timestamp-reply": {
      source: "iana"
    },
    "application/timestamped-data": {
      source: "iana",
      extensions: ["tsd"]
    },
    "application/tlsrpt+gzip": {
      source: "iana"
    },
    "application/tlsrpt+json": {
      source: "iana",
      compressible: !0
    },
    "application/tnauthlist": {
      source: "iana"
    },
    "application/token-introspection+jwt": {
      source: "iana"
    },
    "application/toml": {
      compressible: !0,
      extensions: ["toml"]
    },
    "application/trickle-ice-sdpfrag": {
      source: "iana"
    },
    "application/trig": {
      source: "iana",
      extensions: ["trig"]
    },
    "application/ttml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["ttml"]
    },
    "application/tve-trigger": {
      source: "iana"
    },
    "application/tzif": {
      source: "iana"
    },
    "application/tzif-leap": {
      source: "iana"
    },
    "application/ubjson": {
      compressible: !1,
      extensions: ["ubj"]
    },
    "application/ulpfec": {
      source: "iana"
    },
    "application/urc-grpsheet+xml": {
      source: "iana",
      compressible: !0
    },
    "application/urc-ressheet+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["rsheet"]
    },
    "application/urc-targetdesc+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["td"]
    },
    "application/urc-uisocketdesc+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vcard+json": {
      source: "iana",
      compressible: !0
    },
    "application/vcard+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vemmi": {
      source: "iana"
    },
    "application/vividence.scriptfile": {
      source: "apache"
    },
    "application/vnd.1000minds.decision-model+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["1km"]
    },
    "application/vnd.3gpp-prose+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp-prose-pc3ch+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp-v2x-local-service-information": {
      source: "iana"
    },
    "application/vnd.3gpp.5gnas": {
      source: "iana"
    },
    "application/vnd.3gpp.access-transfer-events+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.bsf+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.gmop+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.gtpc": {
      source: "iana"
    },
    "application/vnd.3gpp.interworking-data": {
      source: "iana"
    },
    "application/vnd.3gpp.lpp": {
      source: "iana"
    },
    "application/vnd.3gpp.mc-signalling-ear": {
      source: "iana"
    },
    "application/vnd.3gpp.mcdata-affiliation-command+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcdata-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcdata-payload": {
      source: "iana"
    },
    "application/vnd.3gpp.mcdata-service-config+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcdata-signalling": {
      source: "iana"
    },
    "application/vnd.3gpp.mcdata-ue-config+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcdata-user-profile+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-affiliation-command+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-floor-request+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-location-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-mbms-usage-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-service-config+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-signed+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-ue-config+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-ue-init-config+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcptt-user-profile+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcvideo-affiliation-command+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcvideo-affiliation-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcvideo-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcvideo-location-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcvideo-mbms-usage-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcvideo-service-config+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcvideo-transmission-request+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcvideo-ue-config+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mcvideo-user-profile+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.mid-call+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.ngap": {
      source: "iana"
    },
    "application/vnd.3gpp.pfcp": {
      source: "iana"
    },
    "application/vnd.3gpp.pic-bw-large": {
      source: "iana",
      extensions: ["plb"]
    },
    "application/vnd.3gpp.pic-bw-small": {
      source: "iana",
      extensions: ["psb"]
    },
    "application/vnd.3gpp.pic-bw-var": {
      source: "iana",
      extensions: ["pvb"]
    },
    "application/vnd.3gpp.s1ap": {
      source: "iana"
    },
    "application/vnd.3gpp.sms": {
      source: "iana"
    },
    "application/vnd.3gpp.sms+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.srvcc-ext+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.srvcc-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.state-and-event-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp.ussd+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp2.bcmcsinfo+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.3gpp2.sms": {
      source: "iana"
    },
    "application/vnd.3gpp2.tcap": {
      source: "iana",
      extensions: ["tcap"]
    },
    "application/vnd.3lightssoftware.imagescal": {
      source: "iana"
    },
    "application/vnd.3m.post-it-notes": {
      source: "iana",
      extensions: ["pwn"]
    },
    "application/vnd.accpac.simply.aso": {
      source: "iana",
      extensions: ["aso"]
    },
    "application/vnd.accpac.simply.imp": {
      source: "iana",
      extensions: ["imp"]
    },
    "application/vnd.acucobol": {
      source: "iana",
      extensions: ["acu"]
    },
    "application/vnd.acucorp": {
      source: "iana",
      extensions: ["atc", "acutc"]
    },
    "application/vnd.adobe.air-application-installer-package+zip": {
      source: "apache",
      compressible: !1,
      extensions: ["air"]
    },
    "application/vnd.adobe.flash.movie": {
      source: "iana"
    },
    "application/vnd.adobe.formscentral.fcdt": {
      source: "iana",
      extensions: ["fcdt"]
    },
    "application/vnd.adobe.fxp": {
      source: "iana",
      extensions: ["fxp", "fxpl"]
    },
    "application/vnd.adobe.partial-upload": {
      source: "iana"
    },
    "application/vnd.adobe.xdp+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xdp"]
    },
    "application/vnd.adobe.xfdf": {
      source: "iana",
      extensions: ["xfdf"]
    },
    "application/vnd.aether.imp": {
      source: "iana"
    },
    "application/vnd.afpc.afplinedata": {
      source: "iana"
    },
    "application/vnd.afpc.afplinedata-pagedef": {
      source: "iana"
    },
    "application/vnd.afpc.cmoca-cmresource": {
      source: "iana"
    },
    "application/vnd.afpc.foca-charset": {
      source: "iana"
    },
    "application/vnd.afpc.foca-codedfont": {
      source: "iana"
    },
    "application/vnd.afpc.foca-codepage": {
      source: "iana"
    },
    "application/vnd.afpc.modca": {
      source: "iana"
    },
    "application/vnd.afpc.modca-cmtable": {
      source: "iana"
    },
    "application/vnd.afpc.modca-formdef": {
      source: "iana"
    },
    "application/vnd.afpc.modca-mediummap": {
      source: "iana"
    },
    "application/vnd.afpc.modca-objectcontainer": {
      source: "iana"
    },
    "application/vnd.afpc.modca-overlay": {
      source: "iana"
    },
    "application/vnd.afpc.modca-pagesegment": {
      source: "iana"
    },
    "application/vnd.age": {
      source: "iana",
      extensions: ["age"]
    },
    "application/vnd.ah-barcode": {
      source: "iana"
    },
    "application/vnd.ahead.space": {
      source: "iana",
      extensions: ["ahead"]
    },
    "application/vnd.airzip.filesecure.azf": {
      source: "iana",
      extensions: ["azf"]
    },
    "application/vnd.airzip.filesecure.azs": {
      source: "iana",
      extensions: ["azs"]
    },
    "application/vnd.amadeus+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.amazon.ebook": {
      source: "apache",
      extensions: ["azw"]
    },
    "application/vnd.amazon.mobi8-ebook": {
      source: "iana"
    },
    "application/vnd.americandynamics.acc": {
      source: "iana",
      extensions: ["acc"]
    },
    "application/vnd.amiga.ami": {
      source: "iana",
      extensions: ["ami"]
    },
    "application/vnd.amundsen.maze+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.android.ota": {
      source: "iana"
    },
    "application/vnd.android.package-archive": {
      source: "apache",
      compressible: !1,
      extensions: ["apk"]
    },
    "application/vnd.anki": {
      source: "iana"
    },
    "application/vnd.anser-web-certificate-issue-initiation": {
      source: "iana",
      extensions: ["cii"]
    },
    "application/vnd.anser-web-funds-transfer-initiation": {
      source: "apache",
      extensions: ["fti"]
    },
    "application/vnd.antix.game-component": {
      source: "iana",
      extensions: ["atx"]
    },
    "application/vnd.apache.arrow.file": {
      source: "iana"
    },
    "application/vnd.apache.arrow.stream": {
      source: "iana"
    },
    "application/vnd.apache.thrift.binary": {
      source: "iana"
    },
    "application/vnd.apache.thrift.compact": {
      source: "iana"
    },
    "application/vnd.apache.thrift.json": {
      source: "iana"
    },
    "application/vnd.api+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.aplextor.warrp+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.apothekende.reservation+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.apple.installer+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mpkg"]
    },
    "application/vnd.apple.keynote": {
      source: "iana",
      extensions: ["key"]
    },
    "application/vnd.apple.mpegurl": {
      source: "iana",
      extensions: ["m3u8"]
    },
    "application/vnd.apple.numbers": {
      source: "iana",
      extensions: ["numbers"]
    },
    "application/vnd.apple.pages": {
      source: "iana",
      extensions: ["pages"]
    },
    "application/vnd.apple.pkpass": {
      compressible: !1,
      extensions: ["pkpass"]
    },
    "application/vnd.arastra.swi": {
      source: "iana"
    },
    "application/vnd.aristanetworks.swi": {
      source: "iana",
      extensions: ["swi"]
    },
    "application/vnd.artisan+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.artsquare": {
      source: "iana"
    },
    "application/vnd.astraea-software.iota": {
      source: "iana",
      extensions: ["iota"]
    },
    "application/vnd.audiograph": {
      source: "iana",
      extensions: ["aep"]
    },
    "application/vnd.autopackage": {
      source: "iana"
    },
    "application/vnd.avalon+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.avistar+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.balsamiq.bmml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["bmml"]
    },
    "application/vnd.balsamiq.bmpr": {
      source: "iana"
    },
    "application/vnd.banana-accounting": {
      source: "iana"
    },
    "application/vnd.bbf.usp.error": {
      source: "iana"
    },
    "application/vnd.bbf.usp.msg": {
      source: "iana"
    },
    "application/vnd.bbf.usp.msg+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.bekitzur-stech+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.bint.med-content": {
      source: "iana"
    },
    "application/vnd.biopax.rdf+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.blink-idb-value-wrapper": {
      source: "iana"
    },
    "application/vnd.blueice.multipass": {
      source: "iana",
      extensions: ["mpm"]
    },
    "application/vnd.bluetooth.ep.oob": {
      source: "iana"
    },
    "application/vnd.bluetooth.le.oob": {
      source: "iana"
    },
    "application/vnd.bmi": {
      source: "iana",
      extensions: ["bmi"]
    },
    "application/vnd.bpf": {
      source: "iana"
    },
    "application/vnd.bpf3": {
      source: "iana"
    },
    "application/vnd.businessobjects": {
      source: "iana",
      extensions: ["rep"]
    },
    "application/vnd.byu.uapi+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.cab-jscript": {
      source: "iana"
    },
    "application/vnd.canon-cpdl": {
      source: "iana"
    },
    "application/vnd.canon-lips": {
      source: "iana"
    },
    "application/vnd.capasystems-pg+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.cendio.thinlinc.clientconf": {
      source: "iana"
    },
    "application/vnd.century-systems.tcp_stream": {
      source: "iana"
    },
    "application/vnd.chemdraw+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["cdxml"]
    },
    "application/vnd.chess-pgn": {
      source: "iana"
    },
    "application/vnd.chipnuts.karaoke-mmd": {
      source: "iana",
      extensions: ["mmd"]
    },
    "application/vnd.ciedi": {
      source: "iana"
    },
    "application/vnd.cinderella": {
      source: "iana",
      extensions: ["cdy"]
    },
    "application/vnd.cirpack.isdn-ext": {
      source: "iana"
    },
    "application/vnd.citationstyles.style+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["csl"]
    },
    "application/vnd.claymore": {
      source: "iana",
      extensions: ["cla"]
    },
    "application/vnd.cloanto.rp9": {
      source: "iana",
      extensions: ["rp9"]
    },
    "application/vnd.clonk.c4group": {
      source: "iana",
      extensions: ["c4g", "c4d", "c4f", "c4p", "c4u"]
    },
    "application/vnd.cluetrust.cartomobile-config": {
      source: "iana",
      extensions: ["c11amc"]
    },
    "application/vnd.cluetrust.cartomobile-config-pkg": {
      source: "iana",
      extensions: ["c11amz"]
    },
    "application/vnd.coffeescript": {
      source: "iana"
    },
    "application/vnd.collabio.xodocuments.document": {
      source: "iana"
    },
    "application/vnd.collabio.xodocuments.document-template": {
      source: "iana"
    },
    "application/vnd.collabio.xodocuments.presentation": {
      source: "iana"
    },
    "application/vnd.collabio.xodocuments.presentation-template": {
      source: "iana"
    },
    "application/vnd.collabio.xodocuments.spreadsheet": {
      source: "iana"
    },
    "application/vnd.collabio.xodocuments.spreadsheet-template": {
      source: "iana"
    },
    "application/vnd.collection+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.collection.doc+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.collection.next+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.comicbook+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.comicbook-rar": {
      source: "iana"
    },
    "application/vnd.commerce-battelle": {
      source: "iana"
    },
    "application/vnd.commonspace": {
      source: "iana",
      extensions: ["csp"]
    },
    "application/vnd.contact.cmsg": {
      source: "iana",
      extensions: ["cdbcmsg"]
    },
    "application/vnd.coreos.ignition+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.cosmocaller": {
      source: "iana",
      extensions: ["cmc"]
    },
    "application/vnd.crick.clicker": {
      source: "iana",
      extensions: ["clkx"]
    },
    "application/vnd.crick.clicker.keyboard": {
      source: "iana",
      extensions: ["clkk"]
    },
    "application/vnd.crick.clicker.palette": {
      source: "iana",
      extensions: ["clkp"]
    },
    "application/vnd.crick.clicker.template": {
      source: "iana",
      extensions: ["clkt"]
    },
    "application/vnd.crick.clicker.wordbank": {
      source: "iana",
      extensions: ["clkw"]
    },
    "application/vnd.criticaltools.wbs+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["wbs"]
    },
    "application/vnd.cryptii.pipe+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.crypto-shade-file": {
      source: "iana"
    },
    "application/vnd.cryptomator.encrypted": {
      source: "iana"
    },
    "application/vnd.cryptomator.vault": {
      source: "iana"
    },
    "application/vnd.ctc-posml": {
      source: "iana",
      extensions: ["pml"]
    },
    "application/vnd.ctct.ws+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.cups-pdf": {
      source: "iana"
    },
    "application/vnd.cups-postscript": {
      source: "iana"
    },
    "application/vnd.cups-ppd": {
      source: "iana",
      extensions: ["ppd"]
    },
    "application/vnd.cups-raster": {
      source: "iana"
    },
    "application/vnd.cups-raw": {
      source: "iana"
    },
    "application/vnd.curl": {
      source: "iana"
    },
    "application/vnd.curl.car": {
      source: "apache",
      extensions: ["car"]
    },
    "application/vnd.curl.pcurl": {
      source: "apache",
      extensions: ["pcurl"]
    },
    "application/vnd.cyan.dean.root+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.cybank": {
      source: "iana"
    },
    "application/vnd.cyclonedx+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.cyclonedx+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.d2l.coursepackage1p0+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.d3m-dataset": {
      source: "iana"
    },
    "application/vnd.d3m-problem": {
      source: "iana"
    },
    "application/vnd.dart": {
      source: "iana",
      compressible: !0,
      extensions: ["dart"]
    },
    "application/vnd.data-vision.rdz": {
      source: "iana",
      extensions: ["rdz"]
    },
    "application/vnd.datapackage+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dataresource+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dbf": {
      source: "iana",
      extensions: ["dbf"]
    },
    "application/vnd.debian.binary-package": {
      source: "iana"
    },
    "application/vnd.dece.data": {
      source: "iana",
      extensions: ["uvf", "uvvf", "uvd", "uvvd"]
    },
    "application/vnd.dece.ttml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["uvt", "uvvt"]
    },
    "application/vnd.dece.unspecified": {
      source: "iana",
      extensions: ["uvx", "uvvx"]
    },
    "application/vnd.dece.zip": {
      source: "iana",
      extensions: ["uvz", "uvvz"]
    },
    "application/vnd.denovo.fcselayout-link": {
      source: "iana",
      extensions: ["fe_launch"]
    },
    "application/vnd.desmume.movie": {
      source: "iana"
    },
    "application/vnd.dir-bi.plate-dl-nosuffix": {
      source: "iana"
    },
    "application/vnd.dm.delegation+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dna": {
      source: "iana",
      extensions: ["dna"]
    },
    "application/vnd.document+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dolby.mlp": {
      source: "apache",
      extensions: ["mlp"]
    },
    "application/vnd.dolby.mobile.1": {
      source: "iana"
    },
    "application/vnd.dolby.mobile.2": {
      source: "iana"
    },
    "application/vnd.doremir.scorecloud-binary-document": {
      source: "iana"
    },
    "application/vnd.dpgraph": {
      source: "iana",
      extensions: ["dpg"]
    },
    "application/vnd.dreamfactory": {
      source: "iana",
      extensions: ["dfac"]
    },
    "application/vnd.drive+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ds-keypoint": {
      source: "apache",
      extensions: ["kpxx"]
    },
    "application/vnd.dtg.local": {
      source: "iana"
    },
    "application/vnd.dtg.local.flash": {
      source: "iana"
    },
    "application/vnd.dtg.local.html": {
      source: "iana"
    },
    "application/vnd.dvb.ait": {
      source: "iana",
      extensions: ["ait"]
    },
    "application/vnd.dvb.dvbisl+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dvb.dvbj": {
      source: "iana"
    },
    "application/vnd.dvb.esgcontainer": {
      source: "iana"
    },
    "application/vnd.dvb.ipdcdftnotifaccess": {
      source: "iana"
    },
    "application/vnd.dvb.ipdcesgaccess": {
      source: "iana"
    },
    "application/vnd.dvb.ipdcesgaccess2": {
      source: "iana"
    },
    "application/vnd.dvb.ipdcesgpdd": {
      source: "iana"
    },
    "application/vnd.dvb.ipdcroaming": {
      source: "iana"
    },
    "application/vnd.dvb.iptv.alfec-base": {
      source: "iana"
    },
    "application/vnd.dvb.iptv.alfec-enhancement": {
      source: "iana"
    },
    "application/vnd.dvb.notif-aggregate-root+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dvb.notif-container+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dvb.notif-generic+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dvb.notif-ia-msglist+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dvb.notif-ia-registration-request+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dvb.notif-ia-registration-response+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dvb.notif-init+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.dvb.pfr": {
      source: "iana"
    },
    "application/vnd.dvb.service": {
      source: "iana",
      extensions: ["svc"]
    },
    "application/vnd.dxr": {
      source: "iana"
    },
    "application/vnd.dynageo": {
      source: "iana",
      extensions: ["geo"]
    },
    "application/vnd.dzr": {
      source: "iana"
    },
    "application/vnd.easykaraoke.cdgdownload": {
      source: "iana"
    },
    "application/vnd.ecdis-update": {
      source: "iana"
    },
    "application/vnd.ecip.rlp": {
      source: "iana"
    },
    "application/vnd.eclipse.ditto+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ecowin.chart": {
      source: "iana",
      extensions: ["mag"]
    },
    "application/vnd.ecowin.filerequest": {
      source: "iana"
    },
    "application/vnd.ecowin.fileupdate": {
      source: "iana"
    },
    "application/vnd.ecowin.series": {
      source: "iana"
    },
    "application/vnd.ecowin.seriesrequest": {
      source: "iana"
    },
    "application/vnd.ecowin.seriesupdate": {
      source: "iana"
    },
    "application/vnd.efi.img": {
      source: "iana"
    },
    "application/vnd.efi.iso": {
      source: "iana"
    },
    "application/vnd.emclient.accessrequest+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.enliven": {
      source: "iana",
      extensions: ["nml"]
    },
    "application/vnd.enphase.envoy": {
      source: "iana"
    },
    "application/vnd.eprints.data+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.epson.esf": {
      source: "iana",
      extensions: ["esf"]
    },
    "application/vnd.epson.msf": {
      source: "iana",
      extensions: ["msf"]
    },
    "application/vnd.epson.quickanime": {
      source: "iana",
      extensions: ["qam"]
    },
    "application/vnd.epson.salt": {
      source: "iana",
      extensions: ["slt"]
    },
    "application/vnd.epson.ssf": {
      source: "iana",
      extensions: ["ssf"]
    },
    "application/vnd.ericsson.quickcall": {
      source: "iana"
    },
    "application/vnd.espass-espass+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.eszigno3+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["es3", "et3"]
    },
    "application/vnd.etsi.aoc+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.asic-e+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.etsi.asic-s+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.etsi.cug+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.iptvcommand+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.iptvdiscovery+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.iptvprofile+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.iptvsad-bc+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.iptvsad-cod+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.iptvsad-npvr+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.iptvservice+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.iptvsync+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.iptvueprofile+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.mcid+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.mheg5": {
      source: "iana"
    },
    "application/vnd.etsi.overload-control-policy-dataset+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.pstn+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.sci+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.simservs+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.timestamp-token": {
      source: "iana"
    },
    "application/vnd.etsi.tsl+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.etsi.tsl.der": {
      source: "iana"
    },
    "application/vnd.eu.kasparian.car+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.eudora.data": {
      source: "iana"
    },
    "application/vnd.evolv.ecig.profile": {
      source: "iana"
    },
    "application/vnd.evolv.ecig.settings": {
      source: "iana"
    },
    "application/vnd.evolv.ecig.theme": {
      source: "iana"
    },
    "application/vnd.exstream-empower+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.exstream-package": {
      source: "iana"
    },
    "application/vnd.ezpix-album": {
      source: "iana",
      extensions: ["ez2"]
    },
    "application/vnd.ezpix-package": {
      source: "iana",
      extensions: ["ez3"]
    },
    "application/vnd.f-secure.mobile": {
      source: "iana"
    },
    "application/vnd.familysearch.gedcom+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.fastcopy-disk-image": {
      source: "iana"
    },
    "application/vnd.fdf": {
      source: "iana",
      extensions: ["fdf"]
    },
    "application/vnd.fdsn.mseed": {
      source: "iana",
      extensions: ["mseed"]
    },
    "application/vnd.fdsn.seed": {
      source: "iana",
      extensions: ["seed", "dataless"]
    },
    "application/vnd.ffsns": {
      source: "iana"
    },
    "application/vnd.ficlab.flb+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.filmit.zfc": {
      source: "iana"
    },
    "application/vnd.fints": {
      source: "iana"
    },
    "application/vnd.firemonkeys.cloudcell": {
      source: "iana"
    },
    "application/vnd.flographit": {
      source: "iana",
      extensions: ["gph"]
    },
    "application/vnd.fluxtime.clip": {
      source: "iana",
      extensions: ["ftc"]
    },
    "application/vnd.font-fontforge-sfd": {
      source: "iana"
    },
    "application/vnd.framemaker": {
      source: "iana",
      extensions: ["fm", "frame", "maker", "book"]
    },
    "application/vnd.frogans.fnc": {
      source: "iana",
      extensions: ["fnc"]
    },
    "application/vnd.frogans.ltf": {
      source: "iana",
      extensions: ["ltf"]
    },
    "application/vnd.fsc.weblaunch": {
      source: "iana",
      extensions: ["fsc"]
    },
    "application/vnd.fujifilm.fb.docuworks": {
      source: "iana"
    },
    "application/vnd.fujifilm.fb.docuworks.binder": {
      source: "iana"
    },
    "application/vnd.fujifilm.fb.docuworks.container": {
      source: "iana"
    },
    "application/vnd.fujifilm.fb.jfi+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.fujitsu.oasys": {
      source: "iana",
      extensions: ["oas"]
    },
    "application/vnd.fujitsu.oasys2": {
      source: "iana",
      extensions: ["oa2"]
    },
    "application/vnd.fujitsu.oasys3": {
      source: "iana",
      extensions: ["oa3"]
    },
    "application/vnd.fujitsu.oasysgp": {
      source: "iana",
      extensions: ["fg5"]
    },
    "application/vnd.fujitsu.oasysprs": {
      source: "iana",
      extensions: ["bh2"]
    },
    "application/vnd.fujixerox.art-ex": {
      source: "iana"
    },
    "application/vnd.fujixerox.art4": {
      source: "iana"
    },
    "application/vnd.fujixerox.ddd": {
      source: "iana",
      extensions: ["ddd"]
    },
    "application/vnd.fujixerox.docuworks": {
      source: "iana",
      extensions: ["xdw"]
    },
    "application/vnd.fujixerox.docuworks.binder": {
      source: "iana",
      extensions: ["xbd"]
    },
    "application/vnd.fujixerox.docuworks.container": {
      source: "iana"
    },
    "application/vnd.fujixerox.hbpl": {
      source: "iana"
    },
    "application/vnd.fut-misnet": {
      source: "iana"
    },
    "application/vnd.futoin+cbor": {
      source: "iana"
    },
    "application/vnd.futoin+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.fuzzysheet": {
      source: "iana",
      extensions: ["fzs"]
    },
    "application/vnd.genomatix.tuxedo": {
      source: "iana",
      extensions: ["txd"]
    },
    "application/vnd.gentics.grd+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.geo+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.geocube+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.geogebra.file": {
      source: "iana",
      extensions: ["ggb"]
    },
    "application/vnd.geogebra.slides": {
      source: "iana"
    },
    "application/vnd.geogebra.tool": {
      source: "iana",
      extensions: ["ggt"]
    },
    "application/vnd.geometry-explorer": {
      source: "iana",
      extensions: ["gex", "gre"]
    },
    "application/vnd.geonext": {
      source: "iana",
      extensions: ["gxt"]
    },
    "application/vnd.geoplan": {
      source: "iana",
      extensions: ["g2w"]
    },
    "application/vnd.geospace": {
      source: "iana",
      extensions: ["g3w"]
    },
    "application/vnd.gerber": {
      source: "iana"
    },
    "application/vnd.globalplatform.card-content-mgt": {
      source: "iana"
    },
    "application/vnd.globalplatform.card-content-mgt-response": {
      source: "iana"
    },
    "application/vnd.gmx": {
      source: "iana",
      extensions: ["gmx"]
    },
    "application/vnd.google-apps.document": {
      compressible: !1,
      extensions: ["gdoc"]
    },
    "application/vnd.google-apps.presentation": {
      compressible: !1,
      extensions: ["gslides"]
    },
    "application/vnd.google-apps.spreadsheet": {
      compressible: !1,
      extensions: ["gsheet"]
    },
    "application/vnd.google-earth.kml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["kml"]
    },
    "application/vnd.google-earth.kmz": {
      source: "iana",
      compressible: !1,
      extensions: ["kmz"]
    },
    "application/vnd.gov.sk.e-form+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.gov.sk.e-form+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.gov.sk.xmldatacontainer+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.grafeq": {
      source: "iana",
      extensions: ["gqf", "gqs"]
    },
    "application/vnd.gridmp": {
      source: "iana"
    },
    "application/vnd.groove-account": {
      source: "iana",
      extensions: ["gac"]
    },
    "application/vnd.groove-help": {
      source: "iana",
      extensions: ["ghf"]
    },
    "application/vnd.groove-identity-message": {
      source: "iana",
      extensions: ["gim"]
    },
    "application/vnd.groove-injector": {
      source: "iana",
      extensions: ["grv"]
    },
    "application/vnd.groove-tool-message": {
      source: "iana",
      extensions: ["gtm"]
    },
    "application/vnd.groove-tool-template": {
      source: "iana",
      extensions: ["tpl"]
    },
    "application/vnd.groove-vcard": {
      source: "iana",
      extensions: ["vcg"]
    },
    "application/vnd.hal+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.hal+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["hal"]
    },
    "application/vnd.handheld-entertainment+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["zmm"]
    },
    "application/vnd.hbci": {
      source: "iana",
      extensions: ["hbci"]
    },
    "application/vnd.hc+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.hcl-bireports": {
      source: "iana"
    },
    "application/vnd.hdt": {
      source: "iana"
    },
    "application/vnd.heroku+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.hhe.lesson-player": {
      source: "iana",
      extensions: ["les"]
    },
    "application/vnd.hl7cda+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/vnd.hl7v2+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/vnd.hp-hpgl": {
      source: "iana",
      extensions: ["hpgl"]
    },
    "application/vnd.hp-hpid": {
      source: "iana",
      extensions: ["hpid"]
    },
    "application/vnd.hp-hps": {
      source: "iana",
      extensions: ["hps"]
    },
    "application/vnd.hp-jlyt": {
      source: "iana",
      extensions: ["jlt"]
    },
    "application/vnd.hp-pcl": {
      source: "iana",
      extensions: ["pcl"]
    },
    "application/vnd.hp-pclxl": {
      source: "iana",
      extensions: ["pclxl"]
    },
    "application/vnd.httphone": {
      source: "iana"
    },
    "application/vnd.hydrostatix.sof-data": {
      source: "iana",
      extensions: ["sfd-hdstx"]
    },
    "application/vnd.hyper+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.hyper-item+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.hyperdrive+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.hzn-3d-crossword": {
      source: "iana"
    },
    "application/vnd.ibm.afplinedata": {
      source: "iana"
    },
    "application/vnd.ibm.electronic-media": {
      source: "iana"
    },
    "application/vnd.ibm.minipay": {
      source: "iana",
      extensions: ["mpy"]
    },
    "application/vnd.ibm.modcap": {
      source: "iana",
      extensions: ["afp", "listafp", "list3820"]
    },
    "application/vnd.ibm.rights-management": {
      source: "iana",
      extensions: ["irm"]
    },
    "application/vnd.ibm.secure-container": {
      source: "iana",
      extensions: ["sc"]
    },
    "application/vnd.iccprofile": {
      source: "iana",
      extensions: ["icc", "icm"]
    },
    "application/vnd.ieee.1905": {
      source: "iana"
    },
    "application/vnd.igloader": {
      source: "iana",
      extensions: ["igl"]
    },
    "application/vnd.imagemeter.folder+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.imagemeter.image+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.immervision-ivp": {
      source: "iana",
      extensions: ["ivp"]
    },
    "application/vnd.immervision-ivu": {
      source: "iana",
      extensions: ["ivu"]
    },
    "application/vnd.ims.imsccv1p1": {
      source: "iana"
    },
    "application/vnd.ims.imsccv1p2": {
      source: "iana"
    },
    "application/vnd.ims.imsccv1p3": {
      source: "iana"
    },
    "application/vnd.ims.lis.v2.result+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ims.lti.v2.toolconsumerprofile+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ims.lti.v2.toolproxy+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ims.lti.v2.toolproxy.id+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ims.lti.v2.toolsettings+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ims.lti.v2.toolsettings.simple+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.informedcontrol.rms+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.informix-visionary": {
      source: "iana"
    },
    "application/vnd.infotech.project": {
      source: "iana"
    },
    "application/vnd.infotech.project+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.innopath.wamp.notification": {
      source: "iana"
    },
    "application/vnd.insors.igm": {
      source: "iana",
      extensions: ["igm"]
    },
    "application/vnd.intercon.formnet": {
      source: "iana",
      extensions: ["xpw", "xpx"]
    },
    "application/vnd.intergeo": {
      source: "iana",
      extensions: ["i2g"]
    },
    "application/vnd.intertrust.digibox": {
      source: "iana"
    },
    "application/vnd.intertrust.nncp": {
      source: "iana"
    },
    "application/vnd.intu.qbo": {
      source: "iana",
      extensions: ["qbo"]
    },
    "application/vnd.intu.qfx": {
      source: "iana",
      extensions: ["qfx"]
    },
    "application/vnd.iptc.g2.catalogitem+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.iptc.g2.conceptitem+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.iptc.g2.knowledgeitem+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.iptc.g2.newsitem+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.iptc.g2.newsmessage+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.iptc.g2.packageitem+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.iptc.g2.planningitem+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ipunplugged.rcprofile": {
      source: "iana",
      extensions: ["rcprofile"]
    },
    "application/vnd.irepository.package+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["irp"]
    },
    "application/vnd.is-xpr": {
      source: "iana",
      extensions: ["xpr"]
    },
    "application/vnd.isac.fcs": {
      source: "iana",
      extensions: ["fcs"]
    },
    "application/vnd.iso11783-10+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.jam": {
      source: "iana",
      extensions: ["jam"]
    },
    "application/vnd.japannet-directory-service": {
      source: "iana"
    },
    "application/vnd.japannet-jpnstore-wakeup": {
      source: "iana"
    },
    "application/vnd.japannet-payment-wakeup": {
      source: "iana"
    },
    "application/vnd.japannet-registration": {
      source: "iana"
    },
    "application/vnd.japannet-registration-wakeup": {
      source: "iana"
    },
    "application/vnd.japannet-setstore-wakeup": {
      source: "iana"
    },
    "application/vnd.japannet-verification": {
      source: "iana"
    },
    "application/vnd.japannet-verification-wakeup": {
      source: "iana"
    },
    "application/vnd.jcp.javame.midlet-rms": {
      source: "iana",
      extensions: ["rms"]
    },
    "application/vnd.jisp": {
      source: "iana",
      extensions: ["jisp"]
    },
    "application/vnd.joost.joda-archive": {
      source: "iana",
      extensions: ["joda"]
    },
    "application/vnd.jsk.isdn-ngn": {
      source: "iana"
    },
    "application/vnd.kahootz": {
      source: "iana",
      extensions: ["ktz", "ktr"]
    },
    "application/vnd.kde.karbon": {
      source: "iana",
      extensions: ["karbon"]
    },
    "application/vnd.kde.kchart": {
      source: "iana",
      extensions: ["chrt"]
    },
    "application/vnd.kde.kformula": {
      source: "iana",
      extensions: ["kfo"]
    },
    "application/vnd.kde.kivio": {
      source: "iana",
      extensions: ["flw"]
    },
    "application/vnd.kde.kontour": {
      source: "iana",
      extensions: ["kon"]
    },
    "application/vnd.kde.kpresenter": {
      source: "iana",
      extensions: ["kpr", "kpt"]
    },
    "application/vnd.kde.kspread": {
      source: "iana",
      extensions: ["ksp"]
    },
    "application/vnd.kde.kword": {
      source: "iana",
      extensions: ["kwd", "kwt"]
    },
    "application/vnd.kenameaapp": {
      source: "iana",
      extensions: ["htke"]
    },
    "application/vnd.kidspiration": {
      source: "iana",
      extensions: ["kia"]
    },
    "application/vnd.kinar": {
      source: "iana",
      extensions: ["kne", "knp"]
    },
    "application/vnd.koan": {
      source: "iana",
      extensions: ["skp", "skd", "skt", "skm"]
    },
    "application/vnd.kodak-descriptor": {
      source: "iana",
      extensions: ["sse"]
    },
    "application/vnd.las": {
      source: "iana"
    },
    "application/vnd.las.las+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.las.las+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["lasxml"]
    },
    "application/vnd.laszip": {
      source: "iana"
    },
    "application/vnd.leap+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.liberty-request+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.llamagraphics.life-balance.desktop": {
      source: "iana",
      extensions: ["lbd"]
    },
    "application/vnd.llamagraphics.life-balance.exchange+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["lbe"]
    },
    "application/vnd.logipipe.circuit+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.loom": {
      source: "iana"
    },
    "application/vnd.lotus-1-2-3": {
      source: "iana",
      extensions: ["123"]
    },
    "application/vnd.lotus-approach": {
      source: "iana",
      extensions: ["apr"]
    },
    "application/vnd.lotus-freelance": {
      source: "iana",
      extensions: ["pre"]
    },
    "application/vnd.lotus-notes": {
      source: "iana",
      extensions: ["nsf"]
    },
    "application/vnd.lotus-organizer": {
      source: "iana",
      extensions: ["org"]
    },
    "application/vnd.lotus-screencam": {
      source: "iana",
      extensions: ["scm"]
    },
    "application/vnd.lotus-wordpro": {
      source: "iana",
      extensions: ["lwp"]
    },
    "application/vnd.macports.portpkg": {
      source: "iana",
      extensions: ["portpkg"]
    },
    "application/vnd.mapbox-vector-tile": {
      source: "iana",
      extensions: ["mvt"]
    },
    "application/vnd.marlin.drm.actiontoken+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.marlin.drm.conftoken+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.marlin.drm.license+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.marlin.drm.mdcf": {
      source: "iana"
    },
    "application/vnd.mason+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.maxar.archive.3tz+zip": {
      source: "iana",
      compressible: !1
    },
    "application/vnd.maxmind.maxmind-db": {
      source: "iana"
    },
    "application/vnd.mcd": {
      source: "iana",
      extensions: ["mcd"]
    },
    "application/vnd.medcalcdata": {
      source: "iana",
      extensions: ["mc1"]
    },
    "application/vnd.mediastation.cdkey": {
      source: "iana",
      extensions: ["cdkey"]
    },
    "application/vnd.meridian-slingshot": {
      source: "iana"
    },
    "application/vnd.mfer": {
      source: "iana",
      extensions: ["mwf"]
    },
    "application/vnd.mfmp": {
      source: "iana",
      extensions: ["mfm"]
    },
    "application/vnd.micro+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.micrografx.flo": {
      source: "iana",
      extensions: ["flo"]
    },
    "application/vnd.micrografx.igx": {
      source: "iana",
      extensions: ["igx"]
    },
    "application/vnd.microsoft.portable-executable": {
      source: "iana"
    },
    "application/vnd.microsoft.windows.thumbnail-cache": {
      source: "iana"
    },
    "application/vnd.miele+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.mif": {
      source: "iana",
      extensions: ["mif"]
    },
    "application/vnd.minisoft-hp3000-save": {
      source: "iana"
    },
    "application/vnd.mitsubishi.misty-guard.trustweb": {
      source: "iana"
    },
    "application/vnd.mobius.daf": {
      source: "iana",
      extensions: ["daf"]
    },
    "application/vnd.mobius.dis": {
      source: "iana",
      extensions: ["dis"]
    },
    "application/vnd.mobius.mbk": {
      source: "iana",
      extensions: ["mbk"]
    },
    "application/vnd.mobius.mqy": {
      source: "iana",
      extensions: ["mqy"]
    },
    "application/vnd.mobius.msl": {
      source: "iana",
      extensions: ["msl"]
    },
    "application/vnd.mobius.plc": {
      source: "iana",
      extensions: ["plc"]
    },
    "application/vnd.mobius.txf": {
      source: "iana",
      extensions: ["txf"]
    },
    "application/vnd.mophun.application": {
      source: "iana",
      extensions: ["mpn"]
    },
    "application/vnd.mophun.certificate": {
      source: "iana",
      extensions: ["mpc"]
    },
    "application/vnd.motorola.flexsuite": {
      source: "iana"
    },
    "application/vnd.motorola.flexsuite.adsi": {
      source: "iana"
    },
    "application/vnd.motorola.flexsuite.fis": {
      source: "iana"
    },
    "application/vnd.motorola.flexsuite.gotap": {
      source: "iana"
    },
    "application/vnd.motorola.flexsuite.kmr": {
      source: "iana"
    },
    "application/vnd.motorola.flexsuite.ttc": {
      source: "iana"
    },
    "application/vnd.motorola.flexsuite.wem": {
      source: "iana"
    },
    "application/vnd.motorola.iprm": {
      source: "iana"
    },
    "application/vnd.mozilla.xul+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xul"]
    },
    "application/vnd.ms-3mfdocument": {
      source: "iana"
    },
    "application/vnd.ms-artgalry": {
      source: "iana",
      extensions: ["cil"]
    },
    "application/vnd.ms-asf": {
      source: "iana"
    },
    "application/vnd.ms-cab-compressed": {
      source: "iana",
      extensions: ["cab"]
    },
    "application/vnd.ms-color.iccprofile": {
      source: "apache"
    },
    "application/vnd.ms-excel": {
      source: "iana",
      compressible: !1,
      extensions: ["xls", "xlm", "xla", "xlc", "xlt", "xlw"]
    },
    "application/vnd.ms-excel.addin.macroenabled.12": {
      source: "iana",
      extensions: ["xlam"]
    },
    "application/vnd.ms-excel.sheet.binary.macroenabled.12": {
      source: "iana",
      extensions: ["xlsb"]
    },
    "application/vnd.ms-excel.sheet.macroenabled.12": {
      source: "iana",
      extensions: ["xlsm"]
    },
    "application/vnd.ms-excel.template.macroenabled.12": {
      source: "iana",
      extensions: ["xltm"]
    },
    "application/vnd.ms-fontobject": {
      source: "iana",
      compressible: !0,
      extensions: ["eot"]
    },
    "application/vnd.ms-htmlhelp": {
      source: "iana",
      extensions: ["chm"]
    },
    "application/vnd.ms-ims": {
      source: "iana",
      extensions: ["ims"]
    },
    "application/vnd.ms-lrm": {
      source: "iana",
      extensions: ["lrm"]
    },
    "application/vnd.ms-office.activex+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ms-officetheme": {
      source: "iana",
      extensions: ["thmx"]
    },
    "application/vnd.ms-opentype": {
      source: "apache",
      compressible: !0
    },
    "application/vnd.ms-outlook": {
      compressible: !1,
      extensions: ["msg"]
    },
    "application/vnd.ms-package.obfuscated-opentype": {
      source: "apache"
    },
    "application/vnd.ms-pki.seccat": {
      source: "apache",
      extensions: ["cat"]
    },
    "application/vnd.ms-pki.stl": {
      source: "apache",
      extensions: ["stl"]
    },
    "application/vnd.ms-playready.initiator+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ms-powerpoint": {
      source: "iana",
      compressible: !1,
      extensions: ["ppt", "pps", "pot"]
    },
    "application/vnd.ms-powerpoint.addin.macroenabled.12": {
      source: "iana",
      extensions: ["ppam"]
    },
    "application/vnd.ms-powerpoint.presentation.macroenabled.12": {
      source: "iana",
      extensions: ["pptm"]
    },
    "application/vnd.ms-powerpoint.slide.macroenabled.12": {
      source: "iana",
      extensions: ["sldm"]
    },
    "application/vnd.ms-powerpoint.slideshow.macroenabled.12": {
      source: "iana",
      extensions: ["ppsm"]
    },
    "application/vnd.ms-powerpoint.template.macroenabled.12": {
      source: "iana",
      extensions: ["potm"]
    },
    "application/vnd.ms-printdevicecapabilities+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ms-printing.printticket+xml": {
      source: "apache",
      compressible: !0
    },
    "application/vnd.ms-printschematicket+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ms-project": {
      source: "iana",
      extensions: ["mpp", "mpt"]
    },
    "application/vnd.ms-tnef": {
      source: "iana"
    },
    "application/vnd.ms-windows.devicepairing": {
      source: "iana"
    },
    "application/vnd.ms-windows.nwprinting.oob": {
      source: "iana"
    },
    "application/vnd.ms-windows.printerpairing": {
      source: "iana"
    },
    "application/vnd.ms-windows.wsd.oob": {
      source: "iana"
    },
    "application/vnd.ms-wmdrm.lic-chlg-req": {
      source: "iana"
    },
    "application/vnd.ms-wmdrm.lic-resp": {
      source: "iana"
    },
    "application/vnd.ms-wmdrm.meter-chlg-req": {
      source: "iana"
    },
    "application/vnd.ms-wmdrm.meter-resp": {
      source: "iana"
    },
    "application/vnd.ms-word.document.macroenabled.12": {
      source: "iana",
      extensions: ["docm"]
    },
    "application/vnd.ms-word.template.macroenabled.12": {
      source: "iana",
      extensions: ["dotm"]
    },
    "application/vnd.ms-works": {
      source: "iana",
      extensions: ["wps", "wks", "wcm", "wdb"]
    },
    "application/vnd.ms-wpl": {
      source: "iana",
      extensions: ["wpl"]
    },
    "application/vnd.ms-xpsdocument": {
      source: "iana",
      compressible: !1,
      extensions: ["xps"]
    },
    "application/vnd.msa-disk-image": {
      source: "iana"
    },
    "application/vnd.mseq": {
      source: "iana",
      extensions: ["mseq"]
    },
    "application/vnd.msign": {
      source: "iana"
    },
    "application/vnd.multiad.creator": {
      source: "iana"
    },
    "application/vnd.multiad.creator.cif": {
      source: "iana"
    },
    "application/vnd.music-niff": {
      source: "iana"
    },
    "application/vnd.musician": {
      source: "iana",
      extensions: ["mus"]
    },
    "application/vnd.muvee.style": {
      source: "iana",
      extensions: ["msty"]
    },
    "application/vnd.mynfc": {
      source: "iana",
      extensions: ["taglet"]
    },
    "application/vnd.nacamar.ybrid+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.ncd.control": {
      source: "iana"
    },
    "application/vnd.ncd.reference": {
      source: "iana"
    },
    "application/vnd.nearst.inv+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.nebumind.line": {
      source: "iana"
    },
    "application/vnd.nervana": {
      source: "iana"
    },
    "application/vnd.netfpx": {
      source: "iana"
    },
    "application/vnd.neurolanguage.nlu": {
      source: "iana",
      extensions: ["nlu"]
    },
    "application/vnd.nimn": {
      source: "iana"
    },
    "application/vnd.nintendo.nitro.rom": {
      source: "iana"
    },
    "application/vnd.nintendo.snes.rom": {
      source: "iana"
    },
    "application/vnd.nitf": {
      source: "iana",
      extensions: ["ntf", "nitf"]
    },
    "application/vnd.noblenet-directory": {
      source: "iana",
      extensions: ["nnd"]
    },
    "application/vnd.noblenet-sealer": {
      source: "iana",
      extensions: ["nns"]
    },
    "application/vnd.noblenet-web": {
      source: "iana",
      extensions: ["nnw"]
    },
    "application/vnd.nokia.catalogs": {
      source: "iana"
    },
    "application/vnd.nokia.conml+wbxml": {
      source: "iana"
    },
    "application/vnd.nokia.conml+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.nokia.iptv.config+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.nokia.isds-radio-presets": {
      source: "iana"
    },
    "application/vnd.nokia.landmark+wbxml": {
      source: "iana"
    },
    "application/vnd.nokia.landmark+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.nokia.landmarkcollection+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.nokia.n-gage.ac+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["ac"]
    },
    "application/vnd.nokia.n-gage.data": {
      source: "iana",
      extensions: ["ngdat"]
    },
    "application/vnd.nokia.n-gage.symbian.install": {
      source: "iana",
      extensions: ["n-gage"]
    },
    "application/vnd.nokia.ncd": {
      source: "iana"
    },
    "application/vnd.nokia.pcd+wbxml": {
      source: "iana"
    },
    "application/vnd.nokia.pcd+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.nokia.radio-preset": {
      source: "iana",
      extensions: ["rpst"]
    },
    "application/vnd.nokia.radio-presets": {
      source: "iana",
      extensions: ["rpss"]
    },
    "application/vnd.novadigm.edm": {
      source: "iana",
      extensions: ["edm"]
    },
    "application/vnd.novadigm.edx": {
      source: "iana",
      extensions: ["edx"]
    },
    "application/vnd.novadigm.ext": {
      source: "iana",
      extensions: ["ext"]
    },
    "application/vnd.ntt-local.content-share": {
      source: "iana"
    },
    "application/vnd.ntt-local.file-transfer": {
      source: "iana"
    },
    "application/vnd.ntt-local.ogw_remote-access": {
      source: "iana"
    },
    "application/vnd.ntt-local.sip-ta_remote": {
      source: "iana"
    },
    "application/vnd.ntt-local.sip-ta_tcp_stream": {
      source: "iana"
    },
    "application/vnd.oasis.opendocument.chart": {
      source: "iana",
      extensions: ["odc"]
    },
    "application/vnd.oasis.opendocument.chart-template": {
      source: "iana",
      extensions: ["otc"]
    },
    "application/vnd.oasis.opendocument.database": {
      source: "iana",
      extensions: ["odb"]
    },
    "application/vnd.oasis.opendocument.formula": {
      source: "iana",
      extensions: ["odf"]
    },
    "application/vnd.oasis.opendocument.formula-template": {
      source: "iana",
      extensions: ["odft"]
    },
    "application/vnd.oasis.opendocument.graphics": {
      source: "iana",
      compressible: !1,
      extensions: ["odg"]
    },
    "application/vnd.oasis.opendocument.graphics-template": {
      source: "iana",
      extensions: ["otg"]
    },
    "application/vnd.oasis.opendocument.image": {
      source: "iana",
      extensions: ["odi"]
    },
    "application/vnd.oasis.opendocument.image-template": {
      source: "iana",
      extensions: ["oti"]
    },
    "application/vnd.oasis.opendocument.presentation": {
      source: "iana",
      compressible: !1,
      extensions: ["odp"]
    },
    "application/vnd.oasis.opendocument.presentation-template": {
      source: "iana",
      extensions: ["otp"]
    },
    "application/vnd.oasis.opendocument.spreadsheet": {
      source: "iana",
      compressible: !1,
      extensions: ["ods"]
    },
    "application/vnd.oasis.opendocument.spreadsheet-template": {
      source: "iana",
      extensions: ["ots"]
    },
    "application/vnd.oasis.opendocument.text": {
      source: "iana",
      compressible: !1,
      extensions: ["odt"]
    },
    "application/vnd.oasis.opendocument.text-master": {
      source: "iana",
      extensions: ["odm"]
    },
    "application/vnd.oasis.opendocument.text-template": {
      source: "iana",
      extensions: ["ott"]
    },
    "application/vnd.oasis.opendocument.text-web": {
      source: "iana",
      extensions: ["oth"]
    },
    "application/vnd.obn": {
      source: "iana"
    },
    "application/vnd.ocf+cbor": {
      source: "iana"
    },
    "application/vnd.oci.image.manifest.v1+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oftn.l10n+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oipf.contentaccessdownload+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oipf.contentaccessstreaming+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oipf.cspg-hexbinary": {
      source: "iana"
    },
    "application/vnd.oipf.dae.svg+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oipf.dae.xhtml+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oipf.mippvcontrolmessage+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oipf.pae.gem": {
      source: "iana"
    },
    "application/vnd.oipf.spdiscovery+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oipf.spdlist+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oipf.ueprofile+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oipf.userprofile+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.olpc-sugar": {
      source: "iana",
      extensions: ["xo"]
    },
    "application/vnd.oma-scws-config": {
      source: "iana"
    },
    "application/vnd.oma-scws-http-request": {
      source: "iana"
    },
    "application/vnd.oma-scws-http-response": {
      source: "iana"
    },
    "application/vnd.oma.bcast.associated-procedure-parameter+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.bcast.drm-trigger+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.bcast.imd+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.bcast.ltkm": {
      source: "iana"
    },
    "application/vnd.oma.bcast.notification+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.bcast.provisioningtrigger": {
      source: "iana"
    },
    "application/vnd.oma.bcast.sgboot": {
      source: "iana"
    },
    "application/vnd.oma.bcast.sgdd+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.bcast.sgdu": {
      source: "iana"
    },
    "application/vnd.oma.bcast.simple-symbol-container": {
      source: "iana"
    },
    "application/vnd.oma.bcast.smartcard-trigger+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.bcast.sprov+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.bcast.stkm": {
      source: "iana"
    },
    "application/vnd.oma.cab-address-book+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.cab-feature-handler+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.cab-pcc+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.cab-subs-invite+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.cab-user-prefs+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.dcd": {
      source: "iana"
    },
    "application/vnd.oma.dcdc": {
      source: "iana"
    },
    "application/vnd.oma.dd2+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["dd2"]
    },
    "application/vnd.oma.drm.risd+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.group-usage-list+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.lwm2m+cbor": {
      source: "iana"
    },
    "application/vnd.oma.lwm2m+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.lwm2m+tlv": {
      source: "iana"
    },
    "application/vnd.oma.pal+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.poc.detailed-progress-report+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.poc.final-report+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.poc.groups+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.poc.invocation-descriptor+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.poc.optimized-progress-report+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.push": {
      source: "iana"
    },
    "application/vnd.oma.scidm.messages+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oma.xcap-directory+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.omads-email+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/vnd.omads-file+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/vnd.omads-folder+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/vnd.omaloc-supl-init": {
      source: "iana"
    },
    "application/vnd.onepager": {
      source: "iana"
    },
    "application/vnd.onepagertamp": {
      source: "iana"
    },
    "application/vnd.onepagertamx": {
      source: "iana"
    },
    "application/vnd.onepagertat": {
      source: "iana"
    },
    "application/vnd.onepagertatp": {
      source: "iana"
    },
    "application/vnd.onepagertatx": {
      source: "iana"
    },
    "application/vnd.openblox.game+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["obgx"]
    },
    "application/vnd.openblox.game-binary": {
      source: "iana"
    },
    "application/vnd.openeye.oeb": {
      source: "iana"
    },
    "application/vnd.openofficeorg.extension": {
      source: "apache",
      extensions: ["oxt"]
    },
    "application/vnd.openstreetmap.data+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["osm"]
    },
    "application/vnd.opentimestamps.ots": {
      source: "iana"
    },
    "application/vnd.openxmlformats-officedocument.custom-properties+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.customxmlproperties+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.drawing+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.drawingml.chart+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.drawingml.chartshapes+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.drawingml.diagramcolors+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.drawingml.diagramdata+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.drawingml.diagramlayout+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.drawingml.diagramstyle+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.extended-properties+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.commentauthors+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.comments+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.handoutmaster+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.notesmaster+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.notesslide+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.presentation": {
      source: "iana",
      compressible: !1,
      extensions: ["pptx"]
    },
    "application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.presprops+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.slide": {
      source: "iana",
      extensions: ["sldx"]
    },
    "application/vnd.openxmlformats-officedocument.presentationml.slide+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.slidelayout+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.slidemaster+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.slideshow": {
      source: "iana",
      extensions: ["ppsx"]
    },
    "application/vnd.openxmlformats-officedocument.presentationml.slideshow.main+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.slideupdateinfo+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.tablestyles+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.tags+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.template": {
      source: "iana",
      extensions: ["potx"]
    },
    "application/vnd.openxmlformats-officedocument.presentationml.template.main+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.presentationml.viewprops+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.calcchain+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.chartsheet+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.comments+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.connections+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.dialogsheet+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.externallink+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.pivotcachedefinition+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.pivotcacherecords+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.pivottable+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.querytable+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.revisionheaders+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.revisionlog+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sharedstrings+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": {
      source: "iana",
      compressible: !1,
      extensions: ["xlsx"]
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheetmetadata+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.table+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.tablesinglecells+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.template": {
      source: "iana",
      extensions: ["xltx"]
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.template.main+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.usernames+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.volatiledependencies+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.theme+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.themeoverride+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.vmldrawing": {
      source: "iana"
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.comments+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document": {
      source: "iana",
      compressible: !1,
      extensions: ["docx"]
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document.glossary+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.endnotes+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.fonttable+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.footer+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.template": {
      source: "iana",
      extensions: ["dotx"]
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.template.main+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-officedocument.wordprocessingml.websettings+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-package.core-properties+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-package.digital-signature-xmlsignature+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.openxmlformats-package.relationships+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oracle.resource+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.orange.indata": {
      source: "iana"
    },
    "application/vnd.osa.netdeploy": {
      source: "iana"
    },
    "application/vnd.osgeo.mapguide.package": {
      source: "iana",
      extensions: ["mgp"]
    },
    "application/vnd.osgi.bundle": {
      source: "iana"
    },
    "application/vnd.osgi.dp": {
      source: "iana",
      extensions: ["dp"]
    },
    "application/vnd.osgi.subsystem": {
      source: "iana",
      extensions: ["esa"]
    },
    "application/vnd.otps.ct-kip+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.oxli.countgraph": {
      source: "iana"
    },
    "application/vnd.pagerduty+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.palm": {
      source: "iana",
      extensions: ["pdb", "pqa", "oprc"]
    },
    "application/vnd.panoply": {
      source: "iana"
    },
    "application/vnd.paos.xml": {
      source: "iana"
    },
    "application/vnd.patentdive": {
      source: "iana"
    },
    "application/vnd.patientecommsdoc": {
      source: "iana"
    },
    "application/vnd.pawaafile": {
      source: "iana",
      extensions: ["paw"]
    },
    "application/vnd.pcos": {
      source: "iana"
    },
    "application/vnd.pg.format": {
      source: "iana",
      extensions: ["str"]
    },
    "application/vnd.pg.osasli": {
      source: "iana",
      extensions: ["ei6"]
    },
    "application/vnd.piaccess.application-licence": {
      source: "iana"
    },
    "application/vnd.picsel": {
      source: "iana",
      extensions: ["efif"]
    },
    "application/vnd.pmi.widget": {
      source: "iana",
      extensions: ["wg"]
    },
    "application/vnd.poc.group-advertisement+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.pocketlearn": {
      source: "iana",
      extensions: ["plf"]
    },
    "application/vnd.powerbuilder6": {
      source: "iana",
      extensions: ["pbd"]
    },
    "application/vnd.powerbuilder6-s": {
      source: "iana"
    },
    "application/vnd.powerbuilder7": {
      source: "iana"
    },
    "application/vnd.powerbuilder7-s": {
      source: "iana"
    },
    "application/vnd.powerbuilder75": {
      source: "iana"
    },
    "application/vnd.powerbuilder75-s": {
      source: "iana"
    },
    "application/vnd.preminet": {
      source: "iana"
    },
    "application/vnd.previewsystems.box": {
      source: "iana",
      extensions: ["box"]
    },
    "application/vnd.proteus.magazine": {
      source: "iana",
      extensions: ["mgz"]
    },
    "application/vnd.psfs": {
      source: "iana"
    },
    "application/vnd.publishare-delta-tree": {
      source: "iana",
      extensions: ["qps"]
    },
    "application/vnd.pvi.ptid1": {
      source: "iana",
      extensions: ["ptid"]
    },
    "application/vnd.pwg-multiplexed": {
      source: "iana"
    },
    "application/vnd.pwg-xhtml-print+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.qualcomm.brew-app-res": {
      source: "iana"
    },
    "application/vnd.quarantainenet": {
      source: "iana"
    },
    "application/vnd.quark.quarkxpress": {
      source: "iana",
      extensions: ["qxd", "qxt", "qwd", "qwt", "qxl", "qxb"]
    },
    "application/vnd.quobject-quoxdocument": {
      source: "iana"
    },
    "application/vnd.radisys.moml+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-audit+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-audit-conf+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-audit-conn+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-audit-dialog+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-audit-stream+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-conf+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-dialog+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-dialog-base+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-dialog-fax-detect+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-dialog-fax-sendrecv+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-dialog-group+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-dialog-speech+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.radisys.msml-dialog-transform+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.rainstor.data": {
      source: "iana"
    },
    "application/vnd.rapid": {
      source: "iana"
    },
    "application/vnd.rar": {
      source: "iana",
      extensions: ["rar"]
    },
    "application/vnd.realvnc.bed": {
      source: "iana",
      extensions: ["bed"]
    },
    "application/vnd.recordare.musicxml": {
      source: "iana",
      extensions: ["mxl"]
    },
    "application/vnd.recordare.musicxml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["musicxml"]
    },
    "application/vnd.renlearn.rlprint": {
      source: "iana"
    },
    "application/vnd.resilient.logic": {
      source: "iana"
    },
    "application/vnd.restful+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.rig.cryptonote": {
      source: "iana",
      extensions: ["cryptonote"]
    },
    "application/vnd.rim.cod": {
      source: "apache",
      extensions: ["cod"]
    },
    "application/vnd.rn-realmedia": {
      source: "apache",
      extensions: ["rm"]
    },
    "application/vnd.rn-realmedia-vbr": {
      source: "apache",
      extensions: ["rmvb"]
    },
    "application/vnd.route66.link66+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["link66"]
    },
    "application/vnd.rs-274x": {
      source: "iana"
    },
    "application/vnd.ruckus.download": {
      source: "iana"
    },
    "application/vnd.s3sms": {
      source: "iana"
    },
    "application/vnd.sailingtracker.track": {
      source: "iana",
      extensions: ["st"]
    },
    "application/vnd.sar": {
      source: "iana"
    },
    "application/vnd.sbm.cid": {
      source: "iana"
    },
    "application/vnd.sbm.mid2": {
      source: "iana"
    },
    "application/vnd.scribus": {
      source: "iana"
    },
    "application/vnd.sealed.3df": {
      source: "iana"
    },
    "application/vnd.sealed.csf": {
      source: "iana"
    },
    "application/vnd.sealed.doc": {
      source: "iana"
    },
    "application/vnd.sealed.eml": {
      source: "iana"
    },
    "application/vnd.sealed.mht": {
      source: "iana"
    },
    "application/vnd.sealed.net": {
      source: "iana"
    },
    "application/vnd.sealed.ppt": {
      source: "iana"
    },
    "application/vnd.sealed.tiff": {
      source: "iana"
    },
    "application/vnd.sealed.xls": {
      source: "iana"
    },
    "application/vnd.sealedmedia.softseal.html": {
      source: "iana"
    },
    "application/vnd.sealedmedia.softseal.pdf": {
      source: "iana"
    },
    "application/vnd.seemail": {
      source: "iana",
      extensions: ["see"]
    },
    "application/vnd.seis+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.sema": {
      source: "iana",
      extensions: ["sema"]
    },
    "application/vnd.semd": {
      source: "iana",
      extensions: ["semd"]
    },
    "application/vnd.semf": {
      source: "iana",
      extensions: ["semf"]
    },
    "application/vnd.shade-save-file": {
      source: "iana"
    },
    "application/vnd.shana.informed.formdata": {
      source: "iana",
      extensions: ["ifm"]
    },
    "application/vnd.shana.informed.formtemplate": {
      source: "iana",
      extensions: ["itp"]
    },
    "application/vnd.shana.informed.interchange": {
      source: "iana",
      extensions: ["iif"]
    },
    "application/vnd.shana.informed.package": {
      source: "iana",
      extensions: ["ipk"]
    },
    "application/vnd.shootproof+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.shopkick+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.shp": {
      source: "iana"
    },
    "application/vnd.shx": {
      source: "iana"
    },
    "application/vnd.sigrok.session": {
      source: "iana"
    },
    "application/vnd.simtech-mindmapper": {
      source: "iana",
      extensions: ["twd", "twds"]
    },
    "application/vnd.siren+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.smaf": {
      source: "iana",
      extensions: ["mmf"]
    },
    "application/vnd.smart.notebook": {
      source: "iana"
    },
    "application/vnd.smart.teacher": {
      source: "iana",
      extensions: ["teacher"]
    },
    "application/vnd.snesdev-page-table": {
      source: "iana"
    },
    "application/vnd.software602.filler.form+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["fo"]
    },
    "application/vnd.software602.filler.form-xml-zip": {
      source: "iana"
    },
    "application/vnd.solent.sdkm+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["sdkm", "sdkd"]
    },
    "application/vnd.spotfire.dxp": {
      source: "iana",
      extensions: ["dxp"]
    },
    "application/vnd.spotfire.sfs": {
      source: "iana",
      extensions: ["sfs"]
    },
    "application/vnd.sqlite3": {
      source: "iana"
    },
    "application/vnd.sss-cod": {
      source: "iana"
    },
    "application/vnd.sss-dtf": {
      source: "iana"
    },
    "application/vnd.sss-ntf": {
      source: "iana"
    },
    "application/vnd.stardivision.calc": {
      source: "apache",
      extensions: ["sdc"]
    },
    "application/vnd.stardivision.draw": {
      source: "apache",
      extensions: ["sda"]
    },
    "application/vnd.stardivision.impress": {
      source: "apache",
      extensions: ["sdd"]
    },
    "application/vnd.stardivision.math": {
      source: "apache",
      extensions: ["smf"]
    },
    "application/vnd.stardivision.writer": {
      source: "apache",
      extensions: ["sdw", "vor"]
    },
    "application/vnd.stardivision.writer-global": {
      source: "apache",
      extensions: ["sgl"]
    },
    "application/vnd.stepmania.package": {
      source: "iana",
      extensions: ["smzip"]
    },
    "application/vnd.stepmania.stepchart": {
      source: "iana",
      extensions: ["sm"]
    },
    "application/vnd.street-stream": {
      source: "iana"
    },
    "application/vnd.sun.wadl+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["wadl"]
    },
    "application/vnd.sun.xml.calc": {
      source: "apache",
      extensions: ["sxc"]
    },
    "application/vnd.sun.xml.calc.template": {
      source: "apache",
      extensions: ["stc"]
    },
    "application/vnd.sun.xml.draw": {
      source: "apache",
      extensions: ["sxd"]
    },
    "application/vnd.sun.xml.draw.template": {
      source: "apache",
      extensions: ["std"]
    },
    "application/vnd.sun.xml.impress": {
      source: "apache",
      extensions: ["sxi"]
    },
    "application/vnd.sun.xml.impress.template": {
      source: "apache",
      extensions: ["sti"]
    },
    "application/vnd.sun.xml.math": {
      source: "apache",
      extensions: ["sxm"]
    },
    "application/vnd.sun.xml.writer": {
      source: "apache",
      extensions: ["sxw"]
    },
    "application/vnd.sun.xml.writer.global": {
      source: "apache",
      extensions: ["sxg"]
    },
    "application/vnd.sun.xml.writer.template": {
      source: "apache",
      extensions: ["stw"]
    },
    "application/vnd.sus-calendar": {
      source: "iana",
      extensions: ["sus", "susp"]
    },
    "application/vnd.svd": {
      source: "iana",
      extensions: ["svd"]
    },
    "application/vnd.swiftview-ics": {
      source: "iana"
    },
    "application/vnd.sycle+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.syft+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.symbian.install": {
      source: "apache",
      extensions: ["sis", "sisx"]
    },
    "application/vnd.syncml+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0,
      extensions: ["xsm"]
    },
    "application/vnd.syncml.dm+wbxml": {
      source: "iana",
      charset: "UTF-8",
      extensions: ["bdm"]
    },
    "application/vnd.syncml.dm+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0,
      extensions: ["xdm"]
    },
    "application/vnd.syncml.dm.notification": {
      source: "iana"
    },
    "application/vnd.syncml.dmddf+wbxml": {
      source: "iana"
    },
    "application/vnd.syncml.dmddf+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0,
      extensions: ["ddf"]
    },
    "application/vnd.syncml.dmtnds+wbxml": {
      source: "iana"
    },
    "application/vnd.syncml.dmtnds+xml": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0
    },
    "application/vnd.syncml.ds.notification": {
      source: "iana"
    },
    "application/vnd.tableschema+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.tao.intent-module-archive": {
      source: "iana",
      extensions: ["tao"]
    },
    "application/vnd.tcpdump.pcap": {
      source: "iana",
      extensions: ["pcap", "cap", "dmp"]
    },
    "application/vnd.think-cell.ppttc+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.tmd.mediaflex.api+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.tml": {
      source: "iana"
    },
    "application/vnd.tmobile-livetv": {
      source: "iana",
      extensions: ["tmo"]
    },
    "application/vnd.tri.onesource": {
      source: "iana"
    },
    "application/vnd.trid.tpt": {
      source: "iana",
      extensions: ["tpt"]
    },
    "application/vnd.triscape.mxs": {
      source: "iana",
      extensions: ["mxs"]
    },
    "application/vnd.trueapp": {
      source: "iana",
      extensions: ["tra"]
    },
    "application/vnd.truedoc": {
      source: "iana"
    },
    "application/vnd.ubisoft.webplayer": {
      source: "iana"
    },
    "application/vnd.ufdl": {
      source: "iana",
      extensions: ["ufd", "ufdl"]
    },
    "application/vnd.uiq.theme": {
      source: "iana",
      extensions: ["utz"]
    },
    "application/vnd.umajin": {
      source: "iana",
      extensions: ["umj"]
    },
    "application/vnd.unity": {
      source: "iana",
      extensions: ["unityweb"]
    },
    "application/vnd.uoml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["uoml"]
    },
    "application/vnd.uplanet.alert": {
      source: "iana"
    },
    "application/vnd.uplanet.alert-wbxml": {
      source: "iana"
    },
    "application/vnd.uplanet.bearer-choice": {
      source: "iana"
    },
    "application/vnd.uplanet.bearer-choice-wbxml": {
      source: "iana"
    },
    "application/vnd.uplanet.cacheop": {
      source: "iana"
    },
    "application/vnd.uplanet.cacheop-wbxml": {
      source: "iana"
    },
    "application/vnd.uplanet.channel": {
      source: "iana"
    },
    "application/vnd.uplanet.channel-wbxml": {
      source: "iana"
    },
    "application/vnd.uplanet.list": {
      source: "iana"
    },
    "application/vnd.uplanet.list-wbxml": {
      source: "iana"
    },
    "application/vnd.uplanet.listcmd": {
      source: "iana"
    },
    "application/vnd.uplanet.listcmd-wbxml": {
      source: "iana"
    },
    "application/vnd.uplanet.signal": {
      source: "iana"
    },
    "application/vnd.uri-map": {
      source: "iana"
    },
    "application/vnd.valve.source.material": {
      source: "iana"
    },
    "application/vnd.vcx": {
      source: "iana",
      extensions: ["vcx"]
    },
    "application/vnd.vd-study": {
      source: "iana"
    },
    "application/vnd.vectorworks": {
      source: "iana"
    },
    "application/vnd.vel+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.verimatrix.vcas": {
      source: "iana"
    },
    "application/vnd.veritone.aion+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.veryant.thin": {
      source: "iana"
    },
    "application/vnd.ves.encrypted": {
      source: "iana"
    },
    "application/vnd.vidsoft.vidconference": {
      source: "iana"
    },
    "application/vnd.visio": {
      source: "iana",
      extensions: ["vsd", "vst", "vss", "vsw"]
    },
    "application/vnd.visionary": {
      source: "iana",
      extensions: ["vis"]
    },
    "application/vnd.vividence.scriptfile": {
      source: "iana"
    },
    "application/vnd.vsf": {
      source: "iana",
      extensions: ["vsf"]
    },
    "application/vnd.wap.sic": {
      source: "iana"
    },
    "application/vnd.wap.slc": {
      source: "iana"
    },
    "application/vnd.wap.wbxml": {
      source: "iana",
      charset: "UTF-8",
      extensions: ["wbxml"]
    },
    "application/vnd.wap.wmlc": {
      source: "iana",
      extensions: ["wmlc"]
    },
    "application/vnd.wap.wmlscriptc": {
      source: "iana",
      extensions: ["wmlsc"]
    },
    "application/vnd.webturbo": {
      source: "iana",
      extensions: ["wtb"]
    },
    "application/vnd.wfa.dpp": {
      source: "iana"
    },
    "application/vnd.wfa.p2p": {
      source: "iana"
    },
    "application/vnd.wfa.wsc": {
      source: "iana"
    },
    "application/vnd.windows.devicepairing": {
      source: "iana"
    },
    "application/vnd.wmc": {
      source: "iana"
    },
    "application/vnd.wmf.bootstrap": {
      source: "iana"
    },
    "application/vnd.wolfram.mathematica": {
      source: "iana"
    },
    "application/vnd.wolfram.mathematica.package": {
      source: "iana"
    },
    "application/vnd.wolfram.player": {
      source: "iana",
      extensions: ["nbp"]
    },
    "application/vnd.wordperfect": {
      source: "iana",
      extensions: ["wpd"]
    },
    "application/vnd.wqd": {
      source: "iana",
      extensions: ["wqd"]
    },
    "application/vnd.wrq-hp3000-labelled": {
      source: "iana"
    },
    "application/vnd.wt.stf": {
      source: "iana",
      extensions: ["stf"]
    },
    "application/vnd.wv.csp+wbxml": {
      source: "iana"
    },
    "application/vnd.wv.csp+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.wv.ssp+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.xacml+json": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.xara": {
      source: "iana",
      extensions: ["xar"]
    },
    "application/vnd.xfdl": {
      source: "iana",
      extensions: ["xfdl"]
    },
    "application/vnd.xfdl.webform": {
      source: "iana"
    },
    "application/vnd.xmi+xml": {
      source: "iana",
      compressible: !0
    },
    "application/vnd.xmpie.cpkg": {
      source: "iana"
    },
    "application/vnd.xmpie.dpkg": {
      source: "iana"
    },
    "application/vnd.xmpie.plan": {
      source: "iana"
    },
    "application/vnd.xmpie.ppkg": {
      source: "iana"
    },
    "application/vnd.xmpie.xlim": {
      source: "iana"
    },
    "application/vnd.yamaha.hv-dic": {
      source: "iana",
      extensions: ["hvd"]
    },
    "application/vnd.yamaha.hv-script": {
      source: "iana",
      extensions: ["hvs"]
    },
    "application/vnd.yamaha.hv-voice": {
      source: "iana",
      extensions: ["hvp"]
    },
    "application/vnd.yamaha.openscoreformat": {
      source: "iana",
      extensions: ["osf"]
    },
    "application/vnd.yamaha.openscoreformat.osfpvg+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["osfpvg"]
    },
    "application/vnd.yamaha.remote-setup": {
      source: "iana"
    },
    "application/vnd.yamaha.smaf-audio": {
      source: "iana",
      extensions: ["saf"]
    },
    "application/vnd.yamaha.smaf-phrase": {
      source: "iana",
      extensions: ["spf"]
    },
    "application/vnd.yamaha.through-ngn": {
      source: "iana"
    },
    "application/vnd.yamaha.tunnel-udpencap": {
      source: "iana"
    },
    "application/vnd.yaoweme": {
      source: "iana"
    },
    "application/vnd.yellowriver-custom-menu": {
      source: "iana",
      extensions: ["cmp"]
    },
    "application/vnd.youtube.yt": {
      source: "iana"
    },
    "application/vnd.zul": {
      source: "iana",
      extensions: ["zir", "zirz"]
    },
    "application/vnd.zzazz.deck+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["zaz"]
    },
    "application/voicexml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["vxml"]
    },
    "application/voucher-cms+json": {
      source: "iana",
      compressible: !0
    },
    "application/vq-rtcpxr": {
      source: "iana"
    },
    "application/wasm": {
      source: "iana",
      compressible: !0,
      extensions: ["wasm"]
    },
    "application/watcherinfo+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["wif"]
    },
    "application/webpush-options+json": {
      source: "iana",
      compressible: !0
    },
    "application/whoispp-query": {
      source: "iana"
    },
    "application/whoispp-response": {
      source: "iana"
    },
    "application/widget": {
      source: "iana",
      extensions: ["wgt"]
    },
    "application/winhlp": {
      source: "apache",
      extensions: ["hlp"]
    },
    "application/wita": {
      source: "iana"
    },
    "application/wordperfect5.1": {
      source: "iana"
    },
    "application/wsdl+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["wsdl"]
    },
    "application/wspolicy+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["wspolicy"]
    },
    "application/x-7z-compressed": {
      source: "apache",
      compressible: !1,
      extensions: ["7z"]
    },
    "application/x-abiword": {
      source: "apache",
      extensions: ["abw"]
    },
    "application/x-ace-compressed": {
      source: "apache",
      extensions: ["ace"]
    },
    "application/x-amf": {
      source: "apache"
    },
    "application/x-apple-diskimage": {
      source: "apache",
      extensions: ["dmg"]
    },
    "application/x-arj": {
      compressible: !1,
      extensions: ["arj"]
    },
    "application/x-authorware-bin": {
      source: "apache",
      extensions: ["aab", "x32", "u32", "vox"]
    },
    "application/x-authorware-map": {
      source: "apache",
      extensions: ["aam"]
    },
    "application/x-authorware-seg": {
      source: "apache",
      extensions: ["aas"]
    },
    "application/x-bcpio": {
      source: "apache",
      extensions: ["bcpio"]
    },
    "application/x-bdoc": {
      compressible: !1,
      extensions: ["bdoc"]
    },
    "application/x-bittorrent": {
      source: "apache",
      extensions: ["torrent"]
    },
    "application/x-blorb": {
      source: "apache",
      extensions: ["blb", "blorb"]
    },
    "application/x-bzip": {
      source: "apache",
      compressible: !1,
      extensions: ["bz"]
    },
    "application/x-bzip2": {
      source: "apache",
      compressible: !1,
      extensions: ["bz2", "boz"]
    },
    "application/x-cbr": {
      source: "apache",
      extensions: ["cbr", "cba", "cbt", "cbz", "cb7"]
    },
    "application/x-cdlink": {
      source: "apache",
      extensions: ["vcd"]
    },
    "application/x-cfs-compressed": {
      source: "apache",
      extensions: ["cfs"]
    },
    "application/x-chat": {
      source: "apache",
      extensions: ["chat"]
    },
    "application/x-chess-pgn": {
      source: "apache",
      extensions: ["pgn"]
    },
    "application/x-chrome-extension": {
      extensions: ["crx"]
    },
    "application/x-cocoa": {
      source: "nginx",
      extensions: ["cco"]
    },
    "application/x-compress": {
      source: "apache"
    },
    "application/x-conference": {
      source: "apache",
      extensions: ["nsc"]
    },
    "application/x-cpio": {
      source: "apache",
      extensions: ["cpio"]
    },
    "application/x-csh": {
      source: "apache",
      extensions: ["csh"]
    },
    "application/x-deb": {
      compressible: !1
    },
    "application/x-debian-package": {
      source: "apache",
      extensions: ["deb", "udeb"]
    },
    "application/x-dgc-compressed": {
      source: "apache",
      extensions: ["dgc"]
    },
    "application/x-director": {
      source: "apache",
      extensions: ["dir", "dcr", "dxr", "cst", "cct", "cxt", "w3d", "fgd", "swa"]
    },
    "application/x-doom": {
      source: "apache",
      extensions: ["wad"]
    },
    "application/x-dtbncx+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["ncx"]
    },
    "application/x-dtbook+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["dtb"]
    },
    "application/x-dtbresource+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["res"]
    },
    "application/x-dvi": {
      source: "apache",
      compressible: !1,
      extensions: ["dvi"]
    },
    "application/x-envoy": {
      source: "apache",
      extensions: ["evy"]
    },
    "application/x-eva": {
      source: "apache",
      extensions: ["eva"]
    },
    "application/x-font-bdf": {
      source: "apache",
      extensions: ["bdf"]
    },
    "application/x-font-dos": {
      source: "apache"
    },
    "application/x-font-framemaker": {
      source: "apache"
    },
    "application/x-font-ghostscript": {
      source: "apache",
      extensions: ["gsf"]
    },
    "application/x-font-libgrx": {
      source: "apache"
    },
    "application/x-font-linux-psf": {
      source: "apache",
      extensions: ["psf"]
    },
    "application/x-font-pcf": {
      source: "apache",
      extensions: ["pcf"]
    },
    "application/x-font-snf": {
      source: "apache",
      extensions: ["snf"]
    },
    "application/x-font-speedo": {
      source: "apache"
    },
    "application/x-font-sunos-news": {
      source: "apache"
    },
    "application/x-font-type1": {
      source: "apache",
      extensions: ["pfa", "pfb", "pfm", "afm"]
    },
    "application/x-font-vfont": {
      source: "apache"
    },
    "application/x-freearc": {
      source: "apache",
      extensions: ["arc"]
    },
    "application/x-futuresplash": {
      source: "apache",
      extensions: ["spl"]
    },
    "application/x-gca-compressed": {
      source: "apache",
      extensions: ["gca"]
    },
    "application/x-glulx": {
      source: "apache",
      extensions: ["ulx"]
    },
    "application/x-gnumeric": {
      source: "apache",
      extensions: ["gnumeric"]
    },
    "application/x-gramps-xml": {
      source: "apache",
      extensions: ["gramps"]
    },
    "application/x-gtar": {
      source: "apache",
      extensions: ["gtar"]
    },
    "application/x-gzip": {
      source: "apache"
    },
    "application/x-hdf": {
      source: "apache",
      extensions: ["hdf"]
    },
    "application/x-httpd-php": {
      compressible: !0,
      extensions: ["php"]
    },
    "application/x-install-instructions": {
      source: "apache",
      extensions: ["install"]
    },
    "application/x-iso9660-image": {
      source: "apache",
      extensions: ["iso"]
    },
    "application/x-iwork-keynote-sffkey": {
      extensions: ["key"]
    },
    "application/x-iwork-numbers-sffnumbers": {
      extensions: ["numbers"]
    },
    "application/x-iwork-pages-sffpages": {
      extensions: ["pages"]
    },
    "application/x-java-archive-diff": {
      source: "nginx",
      extensions: ["jardiff"]
    },
    "application/x-java-jnlp-file": {
      source: "apache",
      compressible: !1,
      extensions: ["jnlp"]
    },
    "application/x-javascript": {
      compressible: !0
    },
    "application/x-keepass2": {
      extensions: ["kdbx"]
    },
    "application/x-latex": {
      source: "apache",
      compressible: !1,
      extensions: ["latex"]
    },
    "application/x-lua-bytecode": {
      extensions: ["luac"]
    },
    "application/x-lzh-compressed": {
      source: "apache",
      extensions: ["lzh", "lha"]
    },
    "application/x-makeself": {
      source: "nginx",
      extensions: ["run"]
    },
    "application/x-mie": {
      source: "apache",
      extensions: ["mie"]
    },
    "application/x-mobipocket-ebook": {
      source: "apache",
      extensions: ["prc", "mobi"]
    },
    "application/x-mpegurl": {
      compressible: !1
    },
    "application/x-ms-application": {
      source: "apache",
      extensions: ["application"]
    },
    "application/x-ms-shortcut": {
      source: "apache",
      extensions: ["lnk"]
    },
    "application/x-ms-wmd": {
      source: "apache",
      extensions: ["wmd"]
    },
    "application/x-ms-wmz": {
      source: "apache",
      extensions: ["wmz"]
    },
    "application/x-ms-xbap": {
      source: "apache",
      extensions: ["xbap"]
    },
    "application/x-msaccess": {
      source: "apache",
      extensions: ["mdb"]
    },
    "application/x-msbinder": {
      source: "apache",
      extensions: ["obd"]
    },
    "application/x-mscardfile": {
      source: "apache",
      extensions: ["crd"]
    },
    "application/x-msclip": {
      source: "apache",
      extensions: ["clp"]
    },
    "application/x-msdos-program": {
      extensions: ["exe"]
    },
    "application/x-msdownload": {
      source: "apache",
      extensions: ["exe", "dll", "com", "bat", "msi"]
    },
    "application/x-msmediaview": {
      source: "apache",
      extensions: ["mvb", "m13", "m14"]
    },
    "application/x-msmetafile": {
      source: "apache",
      extensions: ["wmf", "wmz", "emf", "emz"]
    },
    "application/x-msmoney": {
      source: "apache",
      extensions: ["mny"]
    },
    "application/x-mspublisher": {
      source: "apache",
      extensions: ["pub"]
    },
    "application/x-msschedule": {
      source: "apache",
      extensions: ["scd"]
    },
    "application/x-msterminal": {
      source: "apache",
      extensions: ["trm"]
    },
    "application/x-mswrite": {
      source: "apache",
      extensions: ["wri"]
    },
    "application/x-netcdf": {
      source: "apache",
      extensions: ["nc", "cdf"]
    },
    "application/x-ns-proxy-autoconfig": {
      compressible: !0,
      extensions: ["pac"]
    },
    "application/x-nzb": {
      source: "apache",
      extensions: ["nzb"]
    },
    "application/x-perl": {
      source: "nginx",
      extensions: ["pl", "pm"]
    },
    "application/x-pilot": {
      source: "nginx",
      extensions: ["prc", "pdb"]
    },
    "application/x-pkcs12": {
      source: "apache",
      compressible: !1,
      extensions: ["p12", "pfx"]
    },
    "application/x-pkcs7-certificates": {
      source: "apache",
      extensions: ["p7b", "spc"]
    },
    "application/x-pkcs7-certreqresp": {
      source: "apache",
      extensions: ["p7r"]
    },
    "application/x-pki-message": {
      source: "iana"
    },
    "application/x-rar-compressed": {
      source: "apache",
      compressible: !1,
      extensions: ["rar"]
    },
    "application/x-redhat-package-manager": {
      source: "nginx",
      extensions: ["rpm"]
    },
    "application/x-research-info-systems": {
      source: "apache",
      extensions: ["ris"]
    },
    "application/x-sea": {
      source: "nginx",
      extensions: ["sea"]
    },
    "application/x-sh": {
      source: "apache",
      compressible: !0,
      extensions: ["sh"]
    },
    "application/x-shar": {
      source: "apache",
      extensions: ["shar"]
    },
    "application/x-shockwave-flash": {
      source: "apache",
      compressible: !1,
      extensions: ["swf"]
    },
    "application/x-silverlight-app": {
      source: "apache",
      extensions: ["xap"]
    },
    "application/x-sql": {
      source: "apache",
      extensions: ["sql"]
    },
    "application/x-stuffit": {
      source: "apache",
      compressible: !1,
      extensions: ["sit"]
    },
    "application/x-stuffitx": {
      source: "apache",
      extensions: ["sitx"]
    },
    "application/x-subrip": {
      source: "apache",
      extensions: ["srt"]
    },
    "application/x-sv4cpio": {
      source: "apache",
      extensions: ["sv4cpio"]
    },
    "application/x-sv4crc": {
      source: "apache",
      extensions: ["sv4crc"]
    },
    "application/x-t3vm-image": {
      source: "apache",
      extensions: ["t3"]
    },
    "application/x-tads": {
      source: "apache",
      extensions: ["gam"]
    },
    "application/x-tar": {
      source: "apache",
      compressible: !0,
      extensions: ["tar"]
    },
    "application/x-tcl": {
      source: "apache",
      extensions: ["tcl", "tk"]
    },
    "application/x-tex": {
      source: "apache",
      extensions: ["tex"]
    },
    "application/x-tex-tfm": {
      source: "apache",
      extensions: ["tfm"]
    },
    "application/x-texinfo": {
      source: "apache",
      extensions: ["texinfo", "texi"]
    },
    "application/x-tgif": {
      source: "apache",
      extensions: ["obj"]
    },
    "application/x-ustar": {
      source: "apache",
      extensions: ["ustar"]
    },
    "application/x-virtualbox-hdd": {
      compressible: !0,
      extensions: ["hdd"]
    },
    "application/x-virtualbox-ova": {
      compressible: !0,
      extensions: ["ova"]
    },
    "application/x-virtualbox-ovf": {
      compressible: !0,
      extensions: ["ovf"]
    },
    "application/x-virtualbox-vbox": {
      compressible: !0,
      extensions: ["vbox"]
    },
    "application/x-virtualbox-vbox-extpack": {
      compressible: !1,
      extensions: ["vbox-extpack"]
    },
    "application/x-virtualbox-vdi": {
      compressible: !0,
      extensions: ["vdi"]
    },
    "application/x-virtualbox-vhd": {
      compressible: !0,
      extensions: ["vhd"]
    },
    "application/x-virtualbox-vmdk": {
      compressible: !0,
      extensions: ["vmdk"]
    },
    "application/x-wais-source": {
      source: "apache",
      extensions: ["src"]
    },
    "application/x-web-app-manifest+json": {
      compressible: !0,
      extensions: ["webapp"]
    },
    "application/x-www-form-urlencoded": {
      source: "iana",
      compressible: !0
    },
    "application/x-x509-ca-cert": {
      source: "iana",
      extensions: ["der", "crt", "pem"]
    },
    "application/x-x509-ca-ra-cert": {
      source: "iana"
    },
    "application/x-x509-next-ca-cert": {
      source: "iana"
    },
    "application/x-xfig": {
      source: "apache",
      extensions: ["fig"]
    },
    "application/x-xliff+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["xlf"]
    },
    "application/x-xpinstall": {
      source: "apache",
      compressible: !1,
      extensions: ["xpi"]
    },
    "application/x-xz": {
      source: "apache",
      extensions: ["xz"]
    },
    "application/x-zmachine": {
      source: "apache",
      extensions: ["z1", "z2", "z3", "z4", "z5", "z6", "z7", "z8"]
    },
    "application/x400-bp": {
      source: "iana"
    },
    "application/xacml+xml": {
      source: "iana",
      compressible: !0
    },
    "application/xaml+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["xaml"]
    },
    "application/xcap-att+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xav"]
    },
    "application/xcap-caps+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xca"]
    },
    "application/xcap-diff+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xdf"]
    },
    "application/xcap-el+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xel"]
    },
    "application/xcap-error+xml": {
      source: "iana",
      compressible: !0
    },
    "application/xcap-ns+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xns"]
    },
    "application/xcon-conference-info+xml": {
      source: "iana",
      compressible: !0
    },
    "application/xcon-conference-info-diff+xml": {
      source: "iana",
      compressible: !0
    },
    "application/xenc+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xenc"]
    },
    "application/xhtml+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xhtml", "xht"]
    },
    "application/xhtml-voice+xml": {
      source: "apache",
      compressible: !0
    },
    "application/xliff+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xlf"]
    },
    "application/xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xml", "xsl", "xsd", "rng"]
    },
    "application/xml-dtd": {
      source: "iana",
      compressible: !0,
      extensions: ["dtd"]
    },
    "application/xml-external-parsed-entity": {
      source: "iana"
    },
    "application/xml-patch+xml": {
      source: "iana",
      compressible: !0
    },
    "application/xmpp+xml": {
      source: "iana",
      compressible: !0
    },
    "application/xop+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xop"]
    },
    "application/xproc+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["xpl"]
    },
    "application/xslt+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xsl", "xslt"]
    },
    "application/xspf+xml": {
      source: "apache",
      compressible: !0,
      extensions: ["xspf"]
    },
    "application/xv+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["mxml", "xhvml", "xvml", "xvm"]
    },
    "application/yang": {
      source: "iana",
      extensions: ["yang"]
    },
    "application/yang-data+json": {
      source: "iana",
      compressible: !0
    },
    "application/yang-data+xml": {
      source: "iana",
      compressible: !0
    },
    "application/yang-patch+json": {
      source: "iana",
      compressible: !0
    },
    "application/yang-patch+xml": {
      source: "iana",
      compressible: !0
    },
    "application/yin+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["yin"]
    },
    "application/zip": {
      source: "iana",
      compressible: !1,
      extensions: ["zip"]
    },
    "application/zlib": {
      source: "iana"
    },
    "application/zstd": {
      source: "iana"
    },
    "audio/1d-interleaved-parityfec": {
      source: "iana"
    },
    "audio/32kadpcm": {
      source: "iana"
    },
    "audio/3gpp": {
      source: "iana",
      compressible: !1,
      extensions: ["3gpp"]
    },
    "audio/3gpp2": {
      source: "iana"
    },
    "audio/aac": {
      source: "iana"
    },
    "audio/ac3": {
      source: "iana"
    },
    "audio/adpcm": {
      source: "apache",
      extensions: ["adp"]
    },
    "audio/amr": {
      source: "iana",
      extensions: ["amr"]
    },
    "audio/amr-wb": {
      source: "iana"
    },
    "audio/amr-wb+": {
      source: "iana"
    },
    "audio/aptx": {
      source: "iana"
    },
    "audio/asc": {
      source: "iana"
    },
    "audio/atrac-advanced-lossless": {
      source: "iana"
    },
    "audio/atrac-x": {
      source: "iana"
    },
    "audio/atrac3": {
      source: "iana"
    },
    "audio/basic": {
      source: "iana",
      compressible: !1,
      extensions: ["au", "snd"]
    },
    "audio/bv16": {
      source: "iana"
    },
    "audio/bv32": {
      source: "iana"
    },
    "audio/clearmode": {
      source: "iana"
    },
    "audio/cn": {
      source: "iana"
    },
    "audio/dat12": {
      source: "iana"
    },
    "audio/dls": {
      source: "iana"
    },
    "audio/dsr-es201108": {
      source: "iana"
    },
    "audio/dsr-es202050": {
      source: "iana"
    },
    "audio/dsr-es202211": {
      source: "iana"
    },
    "audio/dsr-es202212": {
      source: "iana"
    },
    "audio/dv": {
      source: "iana"
    },
    "audio/dvi4": {
      source: "iana"
    },
    "audio/eac3": {
      source: "iana"
    },
    "audio/encaprtp": {
      source: "iana"
    },
    "audio/evrc": {
      source: "iana"
    },
    "audio/evrc-qcp": {
      source: "iana"
    },
    "audio/evrc0": {
      source: "iana"
    },
    "audio/evrc1": {
      source: "iana"
    },
    "audio/evrcb": {
      source: "iana"
    },
    "audio/evrcb0": {
      source: "iana"
    },
    "audio/evrcb1": {
      source: "iana"
    },
    "audio/evrcnw": {
      source: "iana"
    },
    "audio/evrcnw0": {
      source: "iana"
    },
    "audio/evrcnw1": {
      source: "iana"
    },
    "audio/evrcwb": {
      source: "iana"
    },
    "audio/evrcwb0": {
      source: "iana"
    },
    "audio/evrcwb1": {
      source: "iana"
    },
    "audio/evs": {
      source: "iana"
    },
    "audio/flexfec": {
      source: "iana"
    },
    "audio/fwdred": {
      source: "iana"
    },
    "audio/g711-0": {
      source: "iana"
    },
    "audio/g719": {
      source: "iana"
    },
    "audio/g722": {
      source: "iana"
    },
    "audio/g7221": {
      source: "iana"
    },
    "audio/g723": {
      source: "iana"
    },
    "audio/g726-16": {
      source: "iana"
    },
    "audio/g726-24": {
      source: "iana"
    },
    "audio/g726-32": {
      source: "iana"
    },
    "audio/g726-40": {
      source: "iana"
    },
    "audio/g728": {
      source: "iana"
    },
    "audio/g729": {
      source: "iana"
    },
    "audio/g7291": {
      source: "iana"
    },
    "audio/g729d": {
      source: "iana"
    },
    "audio/g729e": {
      source: "iana"
    },
    "audio/gsm": {
      source: "iana"
    },
    "audio/gsm-efr": {
      source: "iana"
    },
    "audio/gsm-hr-08": {
      source: "iana"
    },
    "audio/ilbc": {
      source: "iana"
    },
    "audio/ip-mr_v2.5": {
      source: "iana"
    },
    "audio/isac": {
      source: "apache"
    },
    "audio/l16": {
      source: "iana"
    },
    "audio/l20": {
      source: "iana"
    },
    "audio/l24": {
      source: "iana",
      compressible: !1
    },
    "audio/l8": {
      source: "iana"
    },
    "audio/lpc": {
      source: "iana"
    },
    "audio/melp": {
      source: "iana"
    },
    "audio/melp1200": {
      source: "iana"
    },
    "audio/melp2400": {
      source: "iana"
    },
    "audio/melp600": {
      source: "iana"
    },
    "audio/mhas": {
      source: "iana"
    },
    "audio/midi": {
      source: "apache",
      extensions: ["mid", "midi", "kar", "rmi"]
    },
    "audio/mobile-xmf": {
      source: "iana",
      extensions: ["mxmf"]
    },
    "audio/mp3": {
      compressible: !1,
      extensions: ["mp3"]
    },
    "audio/mp4": {
      source: "iana",
      compressible: !1,
      extensions: ["m4a", "mp4a"]
    },
    "audio/mp4a-latm": {
      source: "iana"
    },
    "audio/mpa": {
      source: "iana"
    },
    "audio/mpa-robust": {
      source: "iana"
    },
    "audio/mpeg": {
      source: "iana",
      compressible: !1,
      extensions: ["mpga", "mp2", "mp2a", "mp3", "m2a", "m3a"]
    },
    "audio/mpeg4-generic": {
      source: "iana"
    },
    "audio/musepack": {
      source: "apache"
    },
    "audio/ogg": {
      source: "iana",
      compressible: !1,
      extensions: ["oga", "ogg", "spx", "opus"]
    },
    "audio/opus": {
      source: "iana"
    },
    "audio/parityfec": {
      source: "iana"
    },
    "audio/pcma": {
      source: "iana"
    },
    "audio/pcma-wb": {
      source: "iana"
    },
    "audio/pcmu": {
      source: "iana"
    },
    "audio/pcmu-wb": {
      source: "iana"
    },
    "audio/prs.sid": {
      source: "iana"
    },
    "audio/qcelp": {
      source: "iana"
    },
    "audio/raptorfec": {
      source: "iana"
    },
    "audio/red": {
      source: "iana"
    },
    "audio/rtp-enc-aescm128": {
      source: "iana"
    },
    "audio/rtp-midi": {
      source: "iana"
    },
    "audio/rtploopback": {
      source: "iana"
    },
    "audio/rtx": {
      source: "iana"
    },
    "audio/s3m": {
      source: "apache",
      extensions: ["s3m"]
    },
    "audio/scip": {
      source: "iana"
    },
    "audio/silk": {
      source: "apache",
      extensions: ["sil"]
    },
    "audio/smv": {
      source: "iana"
    },
    "audio/smv-qcp": {
      source: "iana"
    },
    "audio/smv0": {
      source: "iana"
    },
    "audio/sofa": {
      source: "iana"
    },
    "audio/sp-midi": {
      source: "iana"
    },
    "audio/speex": {
      source: "iana"
    },
    "audio/t140c": {
      source: "iana"
    },
    "audio/t38": {
      source: "iana"
    },
    "audio/telephone-event": {
      source: "iana"
    },
    "audio/tetra_acelp": {
      source: "iana"
    },
    "audio/tetra_acelp_bb": {
      source: "iana"
    },
    "audio/tone": {
      source: "iana"
    },
    "audio/tsvcis": {
      source: "iana"
    },
    "audio/uemclip": {
      source: "iana"
    },
    "audio/ulpfec": {
      source: "iana"
    },
    "audio/usac": {
      source: "iana"
    },
    "audio/vdvi": {
      source: "iana"
    },
    "audio/vmr-wb": {
      source: "iana"
    },
    "audio/vnd.3gpp.iufp": {
      source: "iana"
    },
    "audio/vnd.4sb": {
      source: "iana"
    },
    "audio/vnd.audiokoz": {
      source: "iana"
    },
    "audio/vnd.celp": {
      source: "iana"
    },
    "audio/vnd.cisco.nse": {
      source: "iana"
    },
    "audio/vnd.cmles.radio-events": {
      source: "iana"
    },
    "audio/vnd.cns.anp1": {
      source: "iana"
    },
    "audio/vnd.cns.inf1": {
      source: "iana"
    },
    "audio/vnd.dece.audio": {
      source: "iana",
      extensions: ["uva", "uvva"]
    },
    "audio/vnd.digital-winds": {
      source: "iana",
      extensions: ["eol"]
    },
    "audio/vnd.dlna.adts": {
      source: "iana"
    },
    "audio/vnd.dolby.heaac.1": {
      source: "iana"
    },
    "audio/vnd.dolby.heaac.2": {
      source: "iana"
    },
    "audio/vnd.dolby.mlp": {
      source: "iana"
    },
    "audio/vnd.dolby.mps": {
      source: "iana"
    },
    "audio/vnd.dolby.pl2": {
      source: "iana"
    },
    "audio/vnd.dolby.pl2x": {
      source: "iana"
    },
    "audio/vnd.dolby.pl2z": {
      source: "iana"
    },
    "audio/vnd.dolby.pulse.1": {
      source: "iana"
    },
    "audio/vnd.dra": {
      source: "iana",
      extensions: ["dra"]
    },
    "audio/vnd.dts": {
      source: "iana",
      extensions: ["dts"]
    },
    "audio/vnd.dts.hd": {
      source: "iana",
      extensions: ["dtshd"]
    },
    "audio/vnd.dts.uhd": {
      source: "iana"
    },
    "audio/vnd.dvb.file": {
      source: "iana"
    },
    "audio/vnd.everad.plj": {
      source: "iana"
    },
    "audio/vnd.hns.audio": {
      source: "iana"
    },
    "audio/vnd.lucent.voice": {
      source: "iana",
      extensions: ["lvp"]
    },
    "audio/vnd.ms-playready.media.pya": {
      source: "iana",
      extensions: ["pya"]
    },
    "audio/vnd.nokia.mobile-xmf": {
      source: "iana"
    },
    "audio/vnd.nortel.vbk": {
      source: "iana"
    },
    "audio/vnd.nuera.ecelp4800": {
      source: "iana",
      extensions: ["ecelp4800"]
    },
    "audio/vnd.nuera.ecelp7470": {
      source: "iana",
      extensions: ["ecelp7470"]
    },
    "audio/vnd.nuera.ecelp9600": {
      source: "iana",
      extensions: ["ecelp9600"]
    },
    "audio/vnd.octel.sbc": {
      source: "iana"
    },
    "audio/vnd.presonus.multitrack": {
      source: "iana"
    },
    "audio/vnd.qcelp": {
      source: "iana"
    },
    "audio/vnd.rhetorex.32kadpcm": {
      source: "iana"
    },
    "audio/vnd.rip": {
      source: "iana",
      extensions: ["rip"]
    },
    "audio/vnd.rn-realaudio": {
      compressible: !1
    },
    "audio/vnd.sealedmedia.softseal.mpeg": {
      source: "iana"
    },
    "audio/vnd.vmx.cvsd": {
      source: "iana"
    },
    "audio/vnd.wave": {
      compressible: !1
    },
    "audio/vorbis": {
      source: "iana",
      compressible: !1
    },
    "audio/vorbis-config": {
      source: "iana"
    },
    "audio/wav": {
      compressible: !1,
      extensions: ["wav"]
    },
    "audio/wave": {
      compressible: !1,
      extensions: ["wav"]
    },
    "audio/webm": {
      source: "apache",
      compressible: !1,
      extensions: ["weba"]
    },
    "audio/x-aac": {
      source: "apache",
      compressible: !1,
      extensions: ["aac"]
    },
    "audio/x-aiff": {
      source: "apache",
      extensions: ["aif", "aiff", "aifc"]
    },
    "audio/x-caf": {
      source: "apache",
      compressible: !1,
      extensions: ["caf"]
    },
    "audio/x-flac": {
      source: "apache",
      extensions: ["flac"]
    },
    "audio/x-m4a": {
      source: "nginx",
      extensions: ["m4a"]
    },
    "audio/x-matroska": {
      source: "apache",
      extensions: ["mka"]
    },
    "audio/x-mpegurl": {
      source: "apache",
      extensions: ["m3u"]
    },
    "audio/x-ms-wax": {
      source: "apache",
      extensions: ["wax"]
    },
    "audio/x-ms-wma": {
      source: "apache",
      extensions: ["wma"]
    },
    "audio/x-pn-realaudio": {
      source: "apache",
      extensions: ["ram", "ra"]
    },
    "audio/x-pn-realaudio-plugin": {
      source: "apache",
      extensions: ["rmp"]
    },
    "audio/x-realaudio": {
      source: "nginx",
      extensions: ["ra"]
    },
    "audio/x-tta": {
      source: "apache"
    },
    "audio/x-wav": {
      source: "apache",
      extensions: ["wav"]
    },
    "audio/xm": {
      source: "apache",
      extensions: ["xm"]
    },
    "chemical/x-cdx": {
      source: "apache",
      extensions: ["cdx"]
    },
    "chemical/x-cif": {
      source: "apache",
      extensions: ["cif"]
    },
    "chemical/x-cmdf": {
      source: "apache",
      extensions: ["cmdf"]
    },
    "chemical/x-cml": {
      source: "apache",
      extensions: ["cml"]
    },
    "chemical/x-csml": {
      source: "apache",
      extensions: ["csml"]
    },
    "chemical/x-pdb": {
      source: "apache"
    },
    "chemical/x-xyz": {
      source: "apache",
      extensions: ["xyz"]
    },
    "font/collection": {
      source: "iana",
      extensions: ["ttc"]
    },
    "font/otf": {
      source: "iana",
      compressible: !0,
      extensions: ["otf"]
    },
    "font/sfnt": {
      source: "iana"
    },
    "font/ttf": {
      source: "iana",
      compressible: !0,
      extensions: ["ttf"]
    },
    "font/woff": {
      source: "iana",
      extensions: ["woff"]
    },
    "font/woff2": {
      source: "iana",
      extensions: ["woff2"]
    },
    "image/aces": {
      source: "iana",
      extensions: ["exr"]
    },
    "image/apng": {
      compressible: !1,
      extensions: ["apng"]
    },
    "image/avci": {
      source: "iana",
      extensions: ["avci"]
    },
    "image/avcs": {
      source: "iana",
      extensions: ["avcs"]
    },
    "image/avif": {
      source: "iana",
      compressible: !1,
      extensions: ["avif"]
    },
    "image/bmp": {
      source: "iana",
      compressible: !0,
      extensions: ["bmp"]
    },
    "image/cgm": {
      source: "iana",
      extensions: ["cgm"]
    },
    "image/dicom-rle": {
      source: "iana",
      extensions: ["drle"]
    },
    "image/emf": {
      source: "iana",
      extensions: ["emf"]
    },
    "image/fits": {
      source: "iana",
      extensions: ["fits"]
    },
    "image/g3fax": {
      source: "iana",
      extensions: ["g3"]
    },
    "image/gif": {
      source: "iana",
      compressible: !1,
      extensions: ["gif"]
    },
    "image/heic": {
      source: "iana",
      extensions: ["heic"]
    },
    "image/heic-sequence": {
      source: "iana",
      extensions: ["heics"]
    },
    "image/heif": {
      source: "iana",
      extensions: ["heif"]
    },
    "image/heif-sequence": {
      source: "iana",
      extensions: ["heifs"]
    },
    "image/hej2k": {
      source: "iana",
      extensions: ["hej2"]
    },
    "image/hsj2": {
      source: "iana",
      extensions: ["hsj2"]
    },
    "image/ief": {
      source: "iana",
      extensions: ["ief"]
    },
    "image/jls": {
      source: "iana",
      extensions: ["jls"]
    },
    "image/jp2": {
      source: "iana",
      compressible: !1,
      extensions: ["jp2", "jpg2"]
    },
    "image/jpeg": {
      source: "iana",
      compressible: !1,
      extensions: ["jpeg", "jpg", "jpe"]
    },
    "image/jph": {
      source: "iana",
      extensions: ["jph"]
    },
    "image/jphc": {
      source: "iana",
      extensions: ["jhc"]
    },
    "image/jpm": {
      source: "iana",
      compressible: !1,
      extensions: ["jpm"]
    },
    "image/jpx": {
      source: "iana",
      compressible: !1,
      extensions: ["jpx", "jpf"]
    },
    "image/jxr": {
      source: "iana",
      extensions: ["jxr"]
    },
    "image/jxra": {
      source: "iana",
      extensions: ["jxra"]
    },
    "image/jxrs": {
      source: "iana",
      extensions: ["jxrs"]
    },
    "image/jxs": {
      source: "iana",
      extensions: ["jxs"]
    },
    "image/jxsc": {
      source: "iana",
      extensions: ["jxsc"]
    },
    "image/jxsi": {
      source: "iana",
      extensions: ["jxsi"]
    },
    "image/jxss": {
      source: "iana",
      extensions: ["jxss"]
    },
    "image/ktx": {
      source: "iana",
      extensions: ["ktx"]
    },
    "image/ktx2": {
      source: "iana",
      extensions: ["ktx2"]
    },
    "image/naplps": {
      source: "iana"
    },
    "image/pjpeg": {
      compressible: !1
    },
    "image/png": {
      source: "iana",
      compressible: !1,
      extensions: ["png"]
    },
    "image/prs.btif": {
      source: "iana",
      extensions: ["btif"]
    },
    "image/prs.pti": {
      source: "iana",
      extensions: ["pti"]
    },
    "image/pwg-raster": {
      source: "iana"
    },
    "image/sgi": {
      source: "apache",
      extensions: ["sgi"]
    },
    "image/svg+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["svg", "svgz"]
    },
    "image/t38": {
      source: "iana",
      extensions: ["t38"]
    },
    "image/tiff": {
      source: "iana",
      compressible: !1,
      extensions: ["tif", "tiff"]
    },
    "image/tiff-fx": {
      source: "iana",
      extensions: ["tfx"]
    },
    "image/vnd.adobe.photoshop": {
      source: "iana",
      compressible: !0,
      extensions: ["psd"]
    },
    "image/vnd.airzip.accelerator.azv": {
      source: "iana",
      extensions: ["azv"]
    },
    "image/vnd.cns.inf2": {
      source: "iana"
    },
    "image/vnd.dece.graphic": {
      source: "iana",
      extensions: ["uvi", "uvvi", "uvg", "uvvg"]
    },
    "image/vnd.djvu": {
      source: "iana",
      extensions: ["djvu", "djv"]
    },
    "image/vnd.dvb.subtitle": {
      source: "iana",
      extensions: ["sub"]
    },
    "image/vnd.dwg": {
      source: "iana",
      extensions: ["dwg"]
    },
    "image/vnd.dxf": {
      source: "iana",
      extensions: ["dxf"]
    },
    "image/vnd.fastbidsheet": {
      source: "iana",
      extensions: ["fbs"]
    },
    "image/vnd.fpx": {
      source: "iana",
      extensions: ["fpx"]
    },
    "image/vnd.fst": {
      source: "iana",
      extensions: ["fst"]
    },
    "image/vnd.fujixerox.edmics-mmr": {
      source: "iana",
      extensions: ["mmr"]
    },
    "image/vnd.fujixerox.edmics-rlc": {
      source: "iana",
      extensions: ["rlc"]
    },
    "image/vnd.globalgraphics.pgb": {
      source: "iana"
    },
    "image/vnd.microsoft.icon": {
      source: "iana",
      compressible: !0,
      extensions: ["ico"]
    },
    "image/vnd.mix": {
      source: "iana"
    },
    "image/vnd.mozilla.apng": {
      source: "iana"
    },
    "image/vnd.ms-dds": {
      compressible: !0,
      extensions: ["dds"]
    },
    "image/vnd.ms-modi": {
      source: "iana",
      extensions: ["mdi"]
    },
    "image/vnd.ms-photo": {
      source: "apache",
      extensions: ["wdp"]
    },
    "image/vnd.net-fpx": {
      source: "iana",
      extensions: ["npx"]
    },
    "image/vnd.pco.b16": {
      source: "iana",
      extensions: ["b16"]
    },
    "image/vnd.radiance": {
      source: "iana"
    },
    "image/vnd.sealed.png": {
      source: "iana"
    },
    "image/vnd.sealedmedia.softseal.gif": {
      source: "iana"
    },
    "image/vnd.sealedmedia.softseal.jpg": {
      source: "iana"
    },
    "image/vnd.svf": {
      source: "iana"
    },
    "image/vnd.tencent.tap": {
      source: "iana",
      extensions: ["tap"]
    },
    "image/vnd.valve.source.texture": {
      source: "iana",
      extensions: ["vtf"]
    },
    "image/vnd.wap.wbmp": {
      source: "iana",
      extensions: ["wbmp"]
    },
    "image/vnd.xiff": {
      source: "iana",
      extensions: ["xif"]
    },
    "image/vnd.zbrush.pcx": {
      source: "iana",
      extensions: ["pcx"]
    },
    "image/webp": {
      source: "apache",
      extensions: ["webp"]
    },
    "image/wmf": {
      source: "iana",
      extensions: ["wmf"]
    },
    "image/x-3ds": {
      source: "apache",
      extensions: ["3ds"]
    },
    "image/x-cmu-raster": {
      source: "apache",
      extensions: ["ras"]
    },
    "image/x-cmx": {
      source: "apache",
      extensions: ["cmx"]
    },
    "image/x-freehand": {
      source: "apache",
      extensions: ["fh", "fhc", "fh4", "fh5", "fh7"]
    },
    "image/x-icon": {
      source: "apache",
      compressible: !0,
      extensions: ["ico"]
    },
    "image/x-jng": {
      source: "nginx",
      extensions: ["jng"]
    },
    "image/x-mrsid-image": {
      source: "apache",
      extensions: ["sid"]
    },
    "image/x-ms-bmp": {
      source: "nginx",
      compressible: !0,
      extensions: ["bmp"]
    },
    "image/x-pcx": {
      source: "apache",
      extensions: ["pcx"]
    },
    "image/x-pict": {
      source: "apache",
      extensions: ["pic", "pct"]
    },
    "image/x-portable-anymap": {
      source: "apache",
      extensions: ["pnm"]
    },
    "image/x-portable-bitmap": {
      source: "apache",
      extensions: ["pbm"]
    },
    "image/x-portable-graymap": {
      source: "apache",
      extensions: ["pgm"]
    },
    "image/x-portable-pixmap": {
      source: "apache",
      extensions: ["ppm"]
    },
    "image/x-rgb": {
      source: "apache",
      extensions: ["rgb"]
    },
    "image/x-tga": {
      source: "apache",
      extensions: ["tga"]
    },
    "image/x-xbitmap": {
      source: "apache",
      extensions: ["xbm"]
    },
    "image/x-xcf": {
      compressible: !1
    },
    "image/x-xpixmap": {
      source: "apache",
      extensions: ["xpm"]
    },
    "image/x-xwindowdump": {
      source: "apache",
      extensions: ["xwd"]
    },
    "message/cpim": {
      source: "iana"
    },
    "message/delivery-status": {
      source: "iana"
    },
    "message/disposition-notification": {
      source: "iana",
      extensions: ["disposition-notification"]
    },
    "message/external-body": {
      source: "iana"
    },
    "message/feedback-report": {
      source: "iana"
    },
    "message/global": {
      source: "iana",
      extensions: ["u8msg"]
    },
    "message/global-delivery-status": {
      source: "iana",
      extensions: ["u8dsn"]
    },
    "message/global-disposition-notification": {
      source: "iana",
      extensions: ["u8mdn"]
    },
    "message/global-headers": {
      source: "iana",
      extensions: ["u8hdr"]
    },
    "message/http": {
      source: "iana",
      compressible: !1
    },
    "message/imdn+xml": {
      source: "iana",
      compressible: !0
    },
    "message/news": {
      source: "iana"
    },
    "message/partial": {
      source: "iana",
      compressible: !1
    },
    "message/rfc822": {
      source: "iana",
      compressible: !0,
      extensions: ["eml", "mime"]
    },
    "message/s-http": {
      source: "iana"
    },
    "message/sip": {
      source: "iana"
    },
    "message/sipfrag": {
      source: "iana"
    },
    "message/tracking-status": {
      source: "iana"
    },
    "message/vnd.si.simp": {
      source: "iana"
    },
    "message/vnd.wfa.wsc": {
      source: "iana",
      extensions: ["wsc"]
    },
    "model/3mf": {
      source: "iana",
      extensions: ["3mf"]
    },
    "model/e57": {
      source: "iana"
    },
    "model/gltf+json": {
      source: "iana",
      compressible: !0,
      extensions: ["gltf"]
    },
    "model/gltf-binary": {
      source: "iana",
      compressible: !0,
      extensions: ["glb"]
    },
    "model/iges": {
      source: "iana",
      compressible: !1,
      extensions: ["igs", "iges"]
    },
    "model/mesh": {
      source: "iana",
      compressible: !1,
      extensions: ["msh", "mesh", "silo"]
    },
    "model/mtl": {
      source: "iana",
      extensions: ["mtl"]
    },
    "model/obj": {
      source: "iana",
      extensions: ["obj"]
    },
    "model/step": {
      source: "iana"
    },
    "model/step+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["stpx"]
    },
    "model/step+zip": {
      source: "iana",
      compressible: !1,
      extensions: ["stpz"]
    },
    "model/step-xml+zip": {
      source: "iana",
      compressible: !1,
      extensions: ["stpxz"]
    },
    "model/stl": {
      source: "iana",
      extensions: ["stl"]
    },
    "model/vnd.collada+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["dae"]
    },
    "model/vnd.dwf": {
      source: "iana",
      extensions: ["dwf"]
    },
    "model/vnd.flatland.3dml": {
      source: "iana"
    },
    "model/vnd.gdl": {
      source: "iana",
      extensions: ["gdl"]
    },
    "model/vnd.gs-gdl": {
      source: "apache"
    },
    "model/vnd.gs.gdl": {
      source: "iana"
    },
    "model/vnd.gtw": {
      source: "iana",
      extensions: ["gtw"]
    },
    "model/vnd.moml+xml": {
      source: "iana",
      compressible: !0
    },
    "model/vnd.mts": {
      source: "iana",
      extensions: ["mts"]
    },
    "model/vnd.opengex": {
      source: "iana",
      extensions: ["ogex"]
    },
    "model/vnd.parasolid.transmit.binary": {
      source: "iana",
      extensions: ["x_b"]
    },
    "model/vnd.parasolid.transmit.text": {
      source: "iana",
      extensions: ["x_t"]
    },
    "model/vnd.pytha.pyox": {
      source: "iana"
    },
    "model/vnd.rosette.annotated-data-model": {
      source: "iana"
    },
    "model/vnd.sap.vds": {
      source: "iana",
      extensions: ["vds"]
    },
    "model/vnd.usdz+zip": {
      source: "iana",
      compressible: !1,
      extensions: ["usdz"]
    },
    "model/vnd.valve.source.compiled-map": {
      source: "iana",
      extensions: ["bsp"]
    },
    "model/vnd.vtu": {
      source: "iana",
      extensions: ["vtu"]
    },
    "model/vrml": {
      source: "iana",
      compressible: !1,
      extensions: ["wrl", "vrml"]
    },
    "model/x3d+binary": {
      source: "apache",
      compressible: !1,
      extensions: ["x3db", "x3dbz"]
    },
    "model/x3d+fastinfoset": {
      source: "iana",
      extensions: ["x3db"]
    },
    "model/x3d+vrml": {
      source: "apache",
      compressible: !1,
      extensions: ["x3dv", "x3dvz"]
    },
    "model/x3d+xml": {
      source: "iana",
      compressible: !0,
      extensions: ["x3d", "x3dz"]
    },
    "model/x3d-vrml": {
      source: "iana",
      extensions: ["x3dv"]
    },
    "multipart/alternative": {
      source: "iana",
      compressible: !1
    },
    "multipart/appledouble": {
      source: "iana"
    },
    "multipart/byteranges": {
      source: "iana"
    },
    "multipart/digest": {
      source: "iana"
    },
    "multipart/encrypted": {
      source: "iana",
      compressible: !1
    },
    "multipart/form-data": {
      source: "iana",
      compressible: !1
    },
    "multipart/header-set": {
      source: "iana"
    },
    "multipart/mixed": {
      source: "iana"
    },
    "multipart/multilingual": {
      source: "iana"
    },
    "multipart/parallel": {
      source: "iana"
    },
    "multipart/related": {
      source: "iana",
      compressible: !1
    },
    "multipart/report": {
      source: "iana"
    },
    "multipart/signed": {
      source: "iana",
      compressible: !1
    },
    "multipart/vnd.bint.med-plus": {
      source: "iana"
    },
    "multipart/voice-message": {
      source: "iana"
    },
    "multipart/x-mixed-replace": {
      source: "iana"
    },
    "text/1d-interleaved-parityfec": {
      source: "iana"
    },
    "text/cache-manifest": {
      source: "iana",
      compressible: !0,
      extensions: ["appcache", "manifest"]
    },
    "text/calendar": {
      source: "iana",
      extensions: ["ics", "ifb"]
    },
    "text/calender": {
      compressible: !0
    },
    "text/cmd": {
      compressible: !0
    },
    "text/coffeescript": {
      extensions: ["coffee", "litcoffee"]
    },
    "text/cql": {
      source: "iana"
    },
    "text/cql-expression": {
      source: "iana"
    },
    "text/cql-identifier": {
      source: "iana"
    },
    "text/css": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0,
      extensions: ["css"]
    },
    "text/csv": {
      source: "iana",
      compressible: !0,
      extensions: ["csv"]
    },
    "text/csv-schema": {
      source: "iana"
    },
    "text/directory": {
      source: "iana"
    },
    "text/dns": {
      source: "iana"
    },
    "text/ecmascript": {
      source: "iana"
    },
    "text/encaprtp": {
      source: "iana"
    },
    "text/enriched": {
      source: "iana"
    },
    "text/fhirpath": {
      source: "iana"
    },
    "text/flexfec": {
      source: "iana"
    },
    "text/fwdred": {
      source: "iana"
    },
    "text/gff3": {
      source: "iana"
    },
    "text/grammar-ref-list": {
      source: "iana"
    },
    "text/html": {
      source: "iana",
      compressible: !0,
      extensions: ["html", "htm", "shtml"]
    },
    "text/jade": {
      extensions: ["jade"]
    },
    "text/javascript": {
      source: "iana",
      compressible: !0
    },
    "text/jcr-cnd": {
      source: "iana"
    },
    "text/jsx": {
      compressible: !0,
      extensions: ["jsx"]
    },
    "text/less": {
      compressible: !0,
      extensions: ["less"]
    },
    "text/markdown": {
      source: "iana",
      compressible: !0,
      extensions: ["markdown", "md"]
    },
    "text/mathml": {
      source: "nginx",
      extensions: ["mml"]
    },
    "text/mdx": {
      compressible: !0,
      extensions: ["mdx"]
    },
    "text/mizar": {
      source: "iana"
    },
    "text/n3": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0,
      extensions: ["n3"]
    },
    "text/parameters": {
      source: "iana",
      charset: "UTF-8"
    },
    "text/parityfec": {
      source: "iana"
    },
    "text/plain": {
      source: "iana",
      compressible: !0,
      extensions: ["txt", "text", "conf", "def", "list", "log", "in", "ini"]
    },
    "text/provenance-notation": {
      source: "iana",
      charset: "UTF-8"
    },
    "text/prs.fallenstein.rst": {
      source: "iana"
    },
    "text/prs.lines.tag": {
      source: "iana",
      extensions: ["dsc"]
    },
    "text/prs.prop.logic": {
      source: "iana"
    },
    "text/raptorfec": {
      source: "iana"
    },
    "text/red": {
      source: "iana"
    },
    "text/rfc822-headers": {
      source: "iana"
    },
    "text/richtext": {
      source: "iana",
      compressible: !0,
      extensions: ["rtx"]
    },
    "text/rtf": {
      source: "iana",
      compressible: !0,
      extensions: ["rtf"]
    },
    "text/rtp-enc-aescm128": {
      source: "iana"
    },
    "text/rtploopback": {
      source: "iana"
    },
    "text/rtx": {
      source: "iana"
    },
    "text/sgml": {
      source: "iana",
      extensions: ["sgml", "sgm"]
    },
    "text/shaclc": {
      source: "iana"
    },
    "text/shex": {
      source: "iana",
      extensions: ["shex"]
    },
    "text/slim": {
      extensions: ["slim", "slm"]
    },
    "text/spdx": {
      source: "iana",
      extensions: ["spdx"]
    },
    "text/strings": {
      source: "iana"
    },
    "text/stylus": {
      extensions: ["stylus", "styl"]
    },
    "text/t140": {
      source: "iana"
    },
    "text/tab-separated-values": {
      source: "iana",
      compressible: !0,
      extensions: ["tsv"]
    },
    "text/troff": {
      source: "iana",
      extensions: ["t", "tr", "roff", "man", "me", "ms"]
    },
    "text/turtle": {
      source: "iana",
      charset: "UTF-8",
      extensions: ["ttl"]
    },
    "text/ulpfec": {
      source: "iana"
    },
    "text/uri-list": {
      source: "iana",
      compressible: !0,
      extensions: ["uri", "uris", "urls"]
    },
    "text/vcard": {
      source: "iana",
      compressible: !0,
      extensions: ["vcard"]
    },
    "text/vnd.a": {
      source: "iana"
    },
    "text/vnd.abc": {
      source: "iana"
    },
    "text/vnd.ascii-art": {
      source: "iana"
    },
    "text/vnd.curl": {
      source: "iana",
      extensions: ["curl"]
    },
    "text/vnd.curl.dcurl": {
      source: "apache",
      extensions: ["dcurl"]
    },
    "text/vnd.curl.mcurl": {
      source: "apache",
      extensions: ["mcurl"]
    },
    "text/vnd.curl.scurl": {
      source: "apache",
      extensions: ["scurl"]
    },
    "text/vnd.debian.copyright": {
      source: "iana",
      charset: "UTF-8"
    },
    "text/vnd.dmclientscript": {
      source: "iana"
    },
    "text/vnd.dvb.subtitle": {
      source: "iana",
      extensions: ["sub"]
    },
    "text/vnd.esmertec.theme-descriptor": {
      source: "iana",
      charset: "UTF-8"
    },
    "text/vnd.familysearch.gedcom": {
      source: "iana",
      extensions: ["ged"]
    },
    "text/vnd.ficlab.flt": {
      source: "iana"
    },
    "text/vnd.fly": {
      source: "iana",
      extensions: ["fly"]
    },
    "text/vnd.fmi.flexstor": {
      source: "iana",
      extensions: ["flx"]
    },
    "text/vnd.gml": {
      source: "iana"
    },
    "text/vnd.graphviz": {
      source: "iana",
      extensions: ["gv"]
    },
    "text/vnd.hans": {
      source: "iana"
    },
    "text/vnd.hgl": {
      source: "iana"
    },
    "text/vnd.in3d.3dml": {
      source: "iana",
      extensions: ["3dml"]
    },
    "text/vnd.in3d.spot": {
      source: "iana",
      extensions: ["spot"]
    },
    "text/vnd.iptc.newsml": {
      source: "iana"
    },
    "text/vnd.iptc.nitf": {
      source: "iana"
    },
    "text/vnd.latex-z": {
      source: "iana"
    },
    "text/vnd.motorola.reflex": {
      source: "iana"
    },
    "text/vnd.ms-mediapackage": {
      source: "iana"
    },
    "text/vnd.net2phone.commcenter.command": {
      source: "iana"
    },
    "text/vnd.radisys.msml-basic-layout": {
      source: "iana"
    },
    "text/vnd.senx.warpscript": {
      source: "iana"
    },
    "text/vnd.si.uricatalogue": {
      source: "iana"
    },
    "text/vnd.sosi": {
      source: "iana"
    },
    "text/vnd.sun.j2me.app-descriptor": {
      source: "iana",
      charset: "UTF-8",
      extensions: ["jad"]
    },
    "text/vnd.trolltech.linguist": {
      source: "iana",
      charset: "UTF-8"
    },
    "text/vnd.wap.si": {
      source: "iana"
    },
    "text/vnd.wap.sl": {
      source: "iana"
    },
    "text/vnd.wap.wml": {
      source: "iana",
      extensions: ["wml"]
    },
    "text/vnd.wap.wmlscript": {
      source: "iana",
      extensions: ["wmls"]
    },
    "text/vtt": {
      source: "iana",
      charset: "UTF-8",
      compressible: !0,
      extensions: ["vtt"]
    },
    "text/x-asm": {
      source: "apache",
      extensions: ["s", "asm"]
    },
    "text/x-c": {
      source: "apache",
      extensions: ["c", "cc", "cxx", "cpp", "h", "hh", "dic"]
    },
    "text/x-component": {
      source: "nginx",
      extensions: ["htc"]
    },
    "text/x-fortran": {
      source: "apache",
      extensions: ["f", "for", "f77", "f90"]
    },
    "text/x-gwt-rpc": {
      compressible: !0
    },
    "text/x-handlebars-template": {
      extensions: ["hbs"]
    },
    "text/x-java-source": {
      source: "apache",
      extensions: ["java"]
    },
    "text/x-jquery-tmpl": {
      compressible: !0
    },
    "text/x-lua": {
      extensions: ["lua"]
    },
    "text/x-markdown": {
      compressible: !0,
      extensions: ["mkd"]
    },
    "text/x-nfo": {
      source: "apache",
      extensions: ["nfo"]
    },
    "text/x-opml": {
      source: "apache",
      extensions: ["opml"]
    },
    "text/x-org": {
      compressible: !0,
      extensions: ["org"]
    },
    "text/x-pascal": {
      source: "apache",
      extensions: ["p", "pas"]
    },
    "text/x-processing": {
      compressible: !0,
      extensions: ["pde"]
    },
    "text/x-sass": {
      extensions: ["sass"]
    },
    "text/x-scss": {
      extensions: ["scss"]
    },
    "text/x-setext": {
      source: "apache",
      extensions: ["etx"]
    },
    "text/x-sfv": {
      source: "apache",
      extensions: ["sfv"]
    },
    "text/x-suse-ymp": {
      compressible: !0,
      extensions: ["ymp"]
    },
    "text/x-uuencode": {
      source: "apache",
      extensions: ["uu"]
    },
    "text/x-vcalendar": {
      source: "apache",
      extensions: ["vcs"]
    },
    "text/x-vcard": {
      source: "apache",
      extensions: ["vcf"]
    },
    "text/xml": {
      source: "iana",
      compressible: !0,
      extensions: ["xml"]
    },
    "text/xml-external-parsed-entity": {
      source: "iana"
    },
    "text/yaml": {
      compressible: !0,
      extensions: ["yaml", "yml"]
    },
    "video/1d-interleaved-parityfec": {
      source: "iana"
    },
    "video/3gpp": {
      source: "iana",
      extensions: ["3gp", "3gpp"]
    },
    "video/3gpp-tt": {
      source: "iana"
    },
    "video/3gpp2": {
      source: "iana",
      extensions: ["3g2"]
    },
    "video/av1": {
      source: "iana"
    },
    "video/bmpeg": {
      source: "iana"
    },
    "video/bt656": {
      source: "iana"
    },
    "video/celb": {
      source: "iana"
    },
    "video/dv": {
      source: "iana"
    },
    "video/encaprtp": {
      source: "iana"
    },
    "video/ffv1": {
      source: "iana"
    },
    "video/flexfec": {
      source: "iana"
    },
    "video/h261": {
      source: "iana",
      extensions: ["h261"]
    },
    "video/h263": {
      source: "iana",
      extensions: ["h263"]
    },
    "video/h263-1998": {
      source: "iana"
    },
    "video/h263-2000": {
      source: "iana"
    },
    "video/h264": {
      source: "iana",
      extensions: ["h264"]
    },
    "video/h264-rcdo": {
      source: "iana"
    },
    "video/h264-svc": {
      source: "iana"
    },
    "video/h265": {
      source: "iana"
    },
    "video/iso.segment": {
      source: "iana",
      extensions: ["m4s"]
    },
    "video/jpeg": {
      source: "iana",
      extensions: ["jpgv"]
    },
    "video/jpeg2000": {
      source: "iana"
    },
    "video/jpm": {
      source: "apache",
      extensions: ["jpm", "jpgm"]
    },
    "video/jxsv": {
      source: "iana"
    },
    "video/mj2": {
      source: "iana",
      extensions: ["mj2", "mjp2"]
    },
    "video/mp1s": {
      source: "iana"
    },
    "video/mp2p": {
      source: "iana"
    },
    "video/mp2t": {
      source: "iana",
      extensions: ["ts"]
    },
    "video/mp4": {
      source: "iana",
      compressible: !1,
      extensions: ["mp4", "mp4v", "mpg4"]
    },
    "video/mp4v-es": {
      source: "iana"
    },
    "video/mpeg": {
      source: "iana",
      compressible: !1,
      extensions: ["mpeg", "mpg", "mpe", "m1v", "m2v"]
    },
    "video/mpeg4-generic": {
      source: "iana"
    },
    "video/mpv": {
      source: "iana"
    },
    "video/nv": {
      source: "iana"
    },
    "video/ogg": {
      source: "iana",
      compressible: !1,
      extensions: ["ogv"]
    },
    "video/parityfec": {
      source: "iana"
    },
    "video/pointer": {
      source: "iana"
    },
    "video/quicktime": {
      source: "iana",
      compressible: !1,
      extensions: ["qt", "mov"]
    },
    "video/raptorfec": {
      source: "iana"
    },
    "video/raw": {
      source: "iana"
    },
    "video/rtp-enc-aescm128": {
      source: "iana"
    },
    "video/rtploopback": {
      source: "iana"
    },
    "video/rtx": {
      source: "iana"
    },
    "video/scip": {
      source: "iana"
    },
    "video/smpte291": {
      source: "iana"
    },
    "video/smpte292m": {
      source: "iana"
    },
    "video/ulpfec": {
      source: "iana"
    },
    "video/vc1": {
      source: "iana"
    },
    "video/vc2": {
      source: "iana"
    },
    "video/vnd.cctv": {
      source: "iana"
    },
    "video/vnd.dece.hd": {
      source: "iana",
      extensions: ["uvh", "uvvh"]
    },
    "video/vnd.dece.mobile": {
      source: "iana",
      extensions: ["uvm", "uvvm"]
    },
    "video/vnd.dece.mp4": {
      source: "iana"
    },
    "video/vnd.dece.pd": {
      source: "iana",
      extensions: ["uvp", "uvvp"]
    },
    "video/vnd.dece.sd": {
      source: "iana",
      extensions: ["uvs", "uvvs"]
    },
    "video/vnd.dece.video": {
      source: "iana",
      extensions: ["uvv", "uvvv"]
    },
    "video/vnd.directv.mpeg": {
      source: "iana"
    },
    "video/vnd.directv.mpeg-tts": {
      source: "iana"
    },
    "video/vnd.dlna.mpeg-tts": {
      source: "iana"
    },
    "video/vnd.dvb.file": {
      source: "iana",
      extensions: ["dvb"]
    },
    "video/vnd.fvt": {
      source: "iana",
      extensions: ["fvt"]
    },
    "video/vnd.hns.video": {
      source: "iana"
    },
    "video/vnd.iptvforum.1dparityfec-1010": {
      source: "iana"
    },
    "video/vnd.iptvforum.1dparityfec-2005": {
      source: "iana"
    },
    "video/vnd.iptvforum.2dparityfec-1010": {
      source: "iana"
    },
    "video/vnd.iptvforum.2dparityfec-2005": {
      source: "iana"
    },
    "video/vnd.iptvforum.ttsavc": {
      source: "iana"
    },
    "video/vnd.iptvforum.ttsmpeg2": {
      source: "iana"
    },
    "video/vnd.motorola.video": {
      source: "iana"
    },
    "video/vnd.motorola.videop": {
      source: "iana"
    },
    "video/vnd.mpegurl": {
      source: "iana",
      extensions: ["mxu", "m4u"]
    },
    "video/vnd.ms-playready.media.pyv": {
      source: "iana",
      extensions: ["pyv"]
    },
    "video/vnd.nokia.interleaved-multimedia": {
      source: "iana"
    },
    "video/vnd.nokia.mp4vr": {
      source: "iana"
    },
    "video/vnd.nokia.videovoip": {
      source: "iana"
    },
    "video/vnd.objectvideo": {
      source: "iana"
    },
    "video/vnd.radgamettools.bink": {
      source: "iana"
    },
    "video/vnd.radgamettools.smacker": {
      source: "iana"
    },
    "video/vnd.sealed.mpeg1": {
      source: "iana"
    },
    "video/vnd.sealed.mpeg4": {
      source: "iana"
    },
    "video/vnd.sealed.swf": {
      source: "iana"
    },
    "video/vnd.sealedmedia.softseal.mov": {
      source: "iana"
    },
    "video/vnd.uvvu.mp4": {
      source: "iana",
      extensions: ["uvu", "uvvu"]
    },
    "video/vnd.vivo": {
      source: "iana",
      extensions: ["viv"]
    },
    "video/vnd.youtube.yt": {
      source: "iana"
    },
    "video/vp8": {
      source: "iana"
    },
    "video/vp9": {
      source: "iana"
    },
    "video/webm": {
      source: "apache",
      compressible: !1,
      extensions: ["webm"]
    },
    "video/x-f4v": {
      source: "apache",
      extensions: ["f4v"]
    },
    "video/x-fli": {
      source: "apache",
      extensions: ["fli"]
    },
    "video/x-flv": {
      source: "apache",
      compressible: !1,
      extensions: ["flv"]
    },
    "video/x-m4v": {
      source: "apache",
      extensions: ["m4v"]
    },
    "video/x-matroska": {
      source: "apache",
      compressible: !1,
      extensions: ["mkv", "mk3d", "mks"]
    },
    "video/x-mng": {
      source: "apache",
      extensions: ["mng"]
    },
    "video/x-ms-asf": {
      source: "apache",
      extensions: ["asf", "asx"]
    },
    "video/x-ms-vob": {
      source: "apache",
      extensions: ["vob"]
    },
    "video/x-ms-wm": {
      source: "apache",
      extensions: ["wm"]
    },
    "video/x-ms-wmv": {
      source: "apache",
      compressible: !1,
      extensions: ["wmv"]
    },
    "video/x-ms-wmx": {
      source: "apache",
      extensions: ["wmx"]
    },
    "video/x-ms-wvx": {
      source: "apache",
      extensions: ["wvx"]
    },
    "video/x-msvideo": {
      source: "apache",
      extensions: ["avi"]
    },
    "video/x-sgi-movie": {
      source: "apache",
      extensions: ["movie"]
    },
    "video/x-smv": {
      source: "apache",
      extensions: ["smv"]
    },
    "x-conference/x-cooltalk": {
      source: "apache",
      extensions: ["ice"]
    },
    "x-shader/x-fragment": {
      compressible: !0
    },
    "x-shader/x-vertex": {
      compressible: !0
    }
  };
});
var eCt = S((oJi, Zwt) => {
  Zwt.exports = Xwt();
});
var nCt = S(xx => {
  "use strict";

  var BY = eCt(),
    VAn = require("path").extname,
    tCt = /^\s*([^;\s]*)(?:;|\s|$)/,
    GAn = /^text\//i;
  xx.charset = rCt;
  xx.charsets = {
    lookup: rCt
  };
  xx.contentType = QAn;
  xx.extension = zAn;
  xx.extensions = Object.create(null);
  xx.lookup = YAn;
  xx.types = Object.create(null);
  KAn(xx.extensions, xx.types);
  function rCt(t) {
    if (!t || typeof t != "string") return !1;
    var e = tCt.exec(t),
      r = e && BY[e[1].toLowerCase()];
    return r && r.charset ? r.charset : e && GAn.test(e[1]) ? "UTF-8" : !1;
  }
  function QAn(t) {
    if (!t || typeof t != "string") return !1;
    var e = t.indexOf("/") === -1 ? xx.lookup(t) : t;
    if (!e) return !1;
    if (e.indexOf("charset") === -1) {
      var r = xx.charset(e);
      r && (e += "; charset=" + r.toLowerCase());
    }
    return e;
  }
  function zAn(t) {
    if (!t || typeof t != "string") return !1;
    var e = tCt.exec(t),
      r = e && xx.extensions[e[1].toLowerCase()];
    return !r || !r.length ? !1 : r[0];
  }
  function YAn(t) {
    if (!t || typeof t != "string") return !1;
    var e = VAn("x." + t).toLowerCase().substr(1);
    return e && xx.types[e] || !1;
  }
  function KAn(t, e) {
    var r = ["nginx", "apache", void 0, "iana"];
    Object.keys(BY).forEach(function (i) {
      var s = BY[i],
        a = s.extensions;
      if (!(!a || !a.length)) {
        t[i] = a;
        for (var o = 0; o < a.length; o++) {
          var c = a[o];
          if (e[c]) {
            var u = r.indexOf(BY[e[c]].source),
              x = r.indexOf(s.source);
            if (e[c] !== "application/octet-stream" && (u > x || u === x && e[c].substr(0, 12) === "application/")) continue;
          }
          e[c] = i;
        }
      }
    });
  }
});
var sCt = S((uJi, iCt) => {
  iCt.exports = WAn;
  function WAn(t) {
    var e = typeof setImmediate == "function" ? setImmediate : typeof process == "object" && typeof process.nextTick == "function" ? process.nextTick : null;
    e ? e(t) : setTimeout(t, 0);
  }
});
var n9e = S((xJi, oCt) => {
  var aCt = sCt();
  oCt.exports = JAn;
  function JAn(t) {
    var e = !1;
    return aCt(function () {
      e = !0;
    }), function (n, i) {
      e ? t(n, i) : aCt(function () {
        t(n, i);
      });
    };
  }
});
var i9e = S((lJi, cCt) => {
  cCt.exports = XAn;
  function XAn(t) {
    Object.keys(t.jobs).forEach(ZAn.bind(t)), t.jobs = {};
  }
  function ZAn(t) {
    typeof this.jobs[t] == "function" && this.jobs[t]();
  }
});
var s9e = S((dJi, xCt) => {
  var uCt = n9e(),
    e4n = i9e();
  xCt.exports = t4n;
  function t4n(t, e, r, n) {
    var i = r.keyedList ? r.keyedList[r.index] : r.index;
    r.jobs[i] = r4n(e, i, t[i], function (s, a) {
      i in r.jobs && (delete r.jobs[i], s ? e4n(r) : r.results[i] = a, n(s, r.results));
    });
  }
  function r4n(t, e, r, n) {
    var i;
    return t.length == 2 ? i = t(r, uCt(n)) : i = t(r, e, uCt(n)), i;
  }
});
var a9e = S((fJi, lCt) => {
  lCt.exports = n4n;
  function n4n(t, e) {
    var r = !Array.isArray(t),
      n = {
        index: 0,
        keyedList: r || e ? Object.keys(t) : null,
        jobs: {},
        results: r ? {} : [],
        size: r ? Object.keys(t).length : t.length
      };
    return e && n.keyedList.sort(r ? e : function (i, s) {
      return e(t[i], t[s]);
    }), n;
  }
});
var o9e = S((pJi, dCt) => {
  var i4n = i9e(),
    s4n = n9e();
  dCt.exports = a4n;
  function a4n(t) {
    Object.keys(this.jobs).length && (this.index = this.size, i4n(this), s4n(t)(null, this.results));
  }
});
var pCt = S((hJi, fCt) => {
  var o4n = s9e(),
    c4n = a9e(),
    u4n = o9e();
  fCt.exports = x4n;
  function x4n(t, e, r) {
    for (var n = c4n(t); n.index < (n.keyedList || t).length;) o4n(t, e, n, function (i, s) {
      if (i) {
        r(i, s);
        return;
      }
      if (Object.keys(n.jobs).length === 0) {
        r(null, n.results);
        return;
      }
    }), n.index++;
    return u4n.bind(n, r);
  }
});
var c9e = S((mJi, MY) => {
  var hCt = s9e(),
    l4n = a9e(),
    d4n = o9e();
  MY.exports = f4n;
  MY.exports.ascending = mCt;
  MY.exports.descending = p4n;
  function f4n(t, e, r, n) {
    var i = l4n(t, r);
    return hCt(t, e, i, function s(a, o) {
      if (a) {
        n(a, o);
        return;
      }
      if (i.index++, i.index < (i.keyedList || t).length) {
        hCt(t, e, i, s);
        return;
      }
      n(null, i.results);
    }), d4n.bind(i, n);
  }
  function mCt(t, e) {
    return t < e ? -1 : t > e ? 1 : 0;
  }
  function p4n(t, e) {
    return -1 * mCt(t, e);
  }
});
var yCt = S((gJi, gCt) => {
  var h4n = c9e();
  gCt.exports = m4n;
  function m4n(t, e, r) {
    return h4n(t, e, null, r);
  }
});
var ACt = S((yJi, bCt) => {
  bCt.exports = {
    parallel: pCt(),
    serial: yCt(),
    serialOrdered: c9e()
  };
});
var u9e = S((bJi, _Ct) => {
  "use strict";

  _Ct.exports = Object;
});
var vCt = S((AJi, ECt) => {
  "use strict";

  ECt.exports = Error;
});
var SCt = S((_Ji, ICt) => {
  "use strict";

  ICt.exports = EvalError;
});
var CCt = S((EJi, wCt) => {
  "use strict";

  wCt.exports = RangeError;
});
var RCt = S((vJi, TCt) => {
  "use strict";

  TCt.exports = ReferenceError;
});
var DCt = S((IJi, NCt) => {
  "use strict";

  NCt.exports = SyntaxError;
});
var Xy = S((SJi, PCt) => {
  "use strict";

  PCt.exports = TypeError;
});
var kCt = S((wJi, OCt) => {
  "use strict";

  OCt.exports = URIError;
});
var MCt = S((CJi, BCt) => {
  "use strict";

  BCt.exports = Math.abs;
});
var UCt = S((TJi, LCt) => {
  "use strict";

  LCt.exports = Math.floor;
});
var FCt = S((RJi, $Ct) => {
  "use strict";

  $Ct.exports = Math.max;
});
var jCt = S((NJi, qCt) => {
  "use strict";

  qCt.exports = Math.min;
});
var VCt = S((DJi, HCt) => {
  "use strict";

  HCt.exports = Math.pow;
});
var QCt = S((PJi, GCt) => {
  "use strict";

  GCt.exports = Math.round;
});
var YCt = S((OJi, zCt) => {
  "use strict";

  zCt.exports = Number.isNaN || function (e) {
    return e !== e;
  };
});
var WCt = S((kJi, KCt) => {
  "use strict";

  var g4n = YCt();
  KCt.exports = function (e) {
    return g4n(e) || e === 0 ? e : e < 0 ? -1 : 1;
  };
});
var XCt = S((BJi, JCt) => {
  "use strict";

  JCt.exports = Object.getOwnPropertyDescriptor;
});
var x9e = S((MJi, ZCt) => {
  "use strict";

  var LY = XCt();
  if (LY) try {
    LY([], "length");
  } catch {
    LY = null;
  }
  ZCt.exports = LY;
});
var l9e = S((LJi, e8t) => {
  "use strict";

  var UY = Object.defineProperty || !1;
  if (UY) try {
    UY({}, "a", {
      value: 1
    });
  } catch {
    UY = !1;
  }
  e8t.exports = UY;
});
var d9e = S((UJi, t8t) => {
  "use strict";

  t8t.exports = function () {
    if (typeof Symbol != "function" || typeof Object.getOwnPropertySymbols != "function") return !1;
    if (typeof Symbol.iterator == "symbol") return !0;
    var e = {},
      r = Symbol("test"),
      n = Object(r);
    if (typeof r == "string" || Object.prototype.toString.call(r) !== "[object Symbol]" || Object.prototype.toString.call(n) !== "[object Symbol]") return !1;
    var i = 42;
    e[r] = i;
    for (var s in e) return !1;
    if (typeof Object.keys == "function" && Object.keys(e).length !== 0 || typeof Object.getOwnPropertyNames == "function" && Object.getOwnPropertyNames(e).length !== 0) return !1;
    var a = Object.getOwnPropertySymbols(e);
    if (a.length !== 1 || a[0] !== r || !Object.prototype.propertyIsEnumerable.call(e, r)) return !1;
    if (typeof Object.getOwnPropertyDescriptor == "function") {
      var o = Object.getOwnPropertyDescriptor(e, r);
      if (o.value !== i || o.enumerable !== !0) return !1;
    }
    return !0;
  };
});
var i8t = S(($Ji, n8t) => {
  "use strict";

  var r8t = typeof Symbol < "u" && Symbol,
    y4n = d9e();
  n8t.exports = function () {
    return typeof r8t != "function" || typeof Symbol != "function" || typeof r8t("foo") != "symbol" || typeof Symbol("bar") != "symbol" ? !1 : y4n();
  };
});
var f9e = S((FJi, s8t) => {
  "use strict";

  s8t.exports = typeof Reflect < "u" && Reflect.getPrototypeOf || null;
});
var p9e = S((qJi, a8t) => {
  "use strict";

  var b4n = u9e();
  a8t.exports = b4n.getPrototypeOf || null;
});
var u8t = S((jJi, c8t) => {
  "use strict";

  var A4n = "Function.prototype.bind called on incompatible ",
    _4n = Object.prototype.toString,
    E4n = Math.max,
    v4n = "[object Function]",
    o8t = function (e, r) {
      for (var n = [], i = 0; i < e.length; i += 1) n[i] = e[i];
      for (var s = 0; s < r.length; s += 1) n[s + e.length] = r[s];
      return n;
    },
    I4n = function (e, r) {
      for (var n = [], i = r || 0, s = 0; i < e.length; i += 1, s += 1) n[s] = e[i];
      return n;
    },
    S4n = function (t, e) {
      for (var r = "", n = 0; n < t.length; n += 1) r += t[n], n + 1 < t.length && (r += e);
      return r;
    };
  c8t.exports = function (e) {
    var r = this;
    if (typeof r != "function" || _4n.apply(r) !== v4n) throw new TypeError(A4n + r);
    for (var n = I4n(arguments, 1), i, s = function () {
        if (this instanceof i) {
          var x = r.apply(this, o8t(n, arguments));
          return Object(x) === x ? x : this;
        }
        return r.apply(e, o8t(n, arguments));
      }, a = E4n(0, r.length - n.length), o = [], c = 0; c < a; c++) o[c] = "$" + c;
    if (i = Function("binder", "return function (" + S4n(o, ",") + "){ return binder.apply(this,arguments); }")(s), r.prototype) {
      var u = function () {};
      u.prototype = r.prototype, i.prototype = new u(), u.prototype = null;
    }
    return i;
  };
});
var NP = S((HJi, x8t) => {
  "use strict";

  var w4n = u8t();
  x8t.exports = Function.prototype.bind || w4n;
});
var $Y = S((VJi, l8t) => {
  "use strict";

  l8t.exports = Function.prototype.call;
});
var h9e = S((GJi, d8t) => {
  "use strict";

  d8t.exports = Function.prototype.apply;
});
var p8t = S((QJi, f8t) => {
  "use strict";

  f8t.exports = typeof Reflect < "u" && Reflect && Reflect.apply;
});
var m8t = S((zJi, h8t) => {
  "use strict";

  var C4n = NP(),
    T4n = h9e(),
    R4n = $Y(),
    N4n = p8t();
  h8t.exports = N4n || C4n.call(R4n, T4n);
});
var m9e = S((YJi, g8t) => {
  "use strict";

  var D4n = NP(),
    P4n = Xy(),
    O4n = $Y(),
    k4n = m8t();
  g8t.exports = function (e) {
    if (e.length < 1 || typeof e[0] != "function") throw new P4n("a function is required");
    return k4n(D4n, O4n, e);
  };
});
var v8t = S((KJi, E8t) => {
  "use strict";

  var B4n = m9e(),
    y8t = x9e(),
    A8t;
  try {
    A8t = [].__proto__ === Array.prototype;
  } catch (t) {
    if (!t || typeof t != "object" || !("code" in t) || t.code !== "ERR_PROTO_ACCESS") throw t;
  }
  var g9e = !!A8t && y8t && y8t(Object.prototype, "__proto__"),
    _8t = Object,
    b8t = _8t.getPrototypeOf;
  E8t.exports = g9e && typeof g9e.get == "function" ? B4n([g9e.get]) : typeof b8t == "function" ? function (e) {
    return b8t(e == null ? e : _8t(e));
  } : !1;
});
var T8t = S((WJi, C8t) => {
  "use strict";

  var I8t = f9e(),
    S8t = p9e(),
    w8t = v8t();
  C8t.exports = I8t ? function (e) {
    return I8t(e);
  } : S8t ? function (e) {
    if (!e || typeof e != "object" && typeof e != "function") throw new TypeError("getProto: not an object");
    return S8t(e);
  } : w8t ? function (e) {
    return w8t(e);
  } : null;
});
var FY = S((JJi, R8t) => {
  "use strict";

  var M4n = Function.prototype.call,
    L4n = Object.prototype.hasOwnProperty,
    U4n = NP();
  R8t.exports = U4n.call(M4n, L4n);
});
var kP = S((XJi, B8t) => {
  "use strict";

  var wn,
    $4n = u9e(),
    F4n = vCt(),
    q4n = SCt(),
    j4n = CCt(),
    H4n = RCt(),
    mS = DCt(),
    hS = Xy(),
    V4n = kCt(),
    G4n = MCt(),
    Q4n = UCt(),
    z4n = FCt(),
    Y4n = jCt(),
    K4n = VCt(),
    W4n = QCt(),
    J4n = WCt(),
    O8t = Function,
    y9e = function (t) {
      try {
        return O8t("\"use strict\"; return (" + t + ").constructor;")();
      } catch {}
    },
    DP = x9e(),
    X4n = l9e(),
    b9e = function () {
      throw new hS();
    },
    Z4n = DP ? function () {
      try {
        return arguments.callee, b9e;
      } catch {
        try {
          return DP(arguments, "callee").get;
        } catch {
          return b9e;
        }
      }
    }() : b9e,
    fS = i8t()(),
    Lo = T8t(),
    e3n = p9e(),
    t3n = f9e(),
    k8t = h9e(),
    PP = $Y(),
    pS = {},
    r3n = typeof Uint8Array > "u" || !Lo ? wn : Lo(Uint8Array),
    s3 = {
      __proto__: null,
      "%AggregateError%": typeof AggregateError > "u" ? wn : AggregateError,
      "%Array%": Array,
      "%ArrayBuffer%": typeof ArrayBuffer > "u" ? wn : ArrayBuffer,
      "%ArrayIteratorPrototype%": fS && Lo ? Lo([][Symbol.iterator]()) : wn,
      "%AsyncFromSyncIteratorPrototype%": wn,
      "%AsyncFunction%": pS,
      "%AsyncGenerator%": pS,
      "%AsyncGeneratorFunction%": pS,
      "%AsyncIteratorPrototype%": pS,
      "%Atomics%": typeof Atomics > "u" ? wn : Atomics,
      "%BigInt%": typeof BigInt > "u" ? wn : BigInt,
      "%BigInt64Array%": typeof BigInt64Array > "u" ? wn : BigInt64Array,
      "%BigUint64Array%": typeof BigUint64Array > "u" ? wn : BigUint64Array,
      "%Boolean%": Boolean,
      "%DataView%": typeof DataView > "u" ? wn : DataView,
      "%Date%": Date,
      "%decodeURI%": decodeURI,
      "%decodeURIComponent%": decodeURIComponent,
      "%encodeURI%": encodeURI,
      "%encodeURIComponent%": encodeURIComponent,
      "%Error%": F4n,
      "%eval%": eval,
      "%EvalError%": q4n,
      "%Float16Array%": typeof Float16Array > "u" ? wn : Float16Array,
      "%Float32Array%": typeof Float32Array > "u" ? wn : Float32Array,
      "%Float64Array%": typeof Float64Array > "u" ? wn : Float64Array,
      "%FinalizationRegistry%": typeof FinalizationRegistry > "u" ? wn : FinalizationRegistry,
      "%Function%": O8t,
      "%GeneratorFunction%": pS,
      "%Int8Array%": typeof Int8Array > "u" ? wn : Int8Array,
      "%Int16Array%": typeof Int16Array > "u" ? wn : Int16Array,
      "%Int32Array%": typeof Int32Array > "u" ? wn : Int32Array,
      "%isFinite%": isFinite,
      "%isNaN%": isNaN,
      "%IteratorPrototype%": fS && Lo ? Lo(Lo([][Symbol.iterator]())) : wn,
      "%JSON%": typeof JSON == "object" ? JSON : wn,
      "%Map%": typeof Map > "u" ? wn : Map,
      "%MapIteratorPrototype%": typeof Map > "u" || !fS || !Lo ? wn : Lo(new Map()[Symbol.iterator]()),
      "%Math%": Math,
      "%Number%": Number,
      "%Object%": $4n,
      "%Object.getOwnPropertyDescriptor%": DP,
      "%parseFloat%": parseFloat,
      "%parseInt%": parseInt,
      "%Promise%": typeof Promise > "u" ? wn : Promise,
      "%Proxy%": typeof Proxy > "u" ? wn : Proxy,
      "%RangeError%": j4n,
      "%ReferenceError%": H4n,
      "%Reflect%": typeof Reflect > "u" ? wn : Reflect,
      "%RegExp%": RegExp,
      "%Set%": typeof Set > "u" ? wn : Set,
      "%SetIteratorPrototype%": typeof Set > "u" || !fS || !Lo ? wn : Lo(new Set()[Symbol.iterator]()),
      "%SharedArrayBuffer%": typeof SharedArrayBuffer > "u" ? wn : SharedArrayBuffer,
      "%String%": String,
      "%StringIteratorPrototype%": fS && Lo ? Lo(""[Symbol.iterator]()) : wn,
      "%Symbol%": fS ? Symbol : wn,
      "%SyntaxError%": mS,
      "%ThrowTypeError%": Z4n,
      "%TypedArray%": r3n,
      "%TypeError%": hS,
      "%Uint8Array%": typeof Uint8Array > "u" ? wn : Uint8Array,
      "%Uint8ClampedArray%": typeof Uint8ClampedArray > "u" ? wn : Uint8ClampedArray,
      "%Uint16Array%": typeof Uint16Array > "u" ? wn : Uint16Array,
      "%Uint32Array%": typeof Uint32Array > "u" ? wn : Uint32Array,
      "%URIError%": V4n,
      "%WeakMap%": typeof WeakMap > "u" ? wn : WeakMap,
      "%WeakRef%": typeof WeakRef > "u" ? wn : WeakRef,
      "%WeakSet%": typeof WeakSet > "u" ? wn : WeakSet,
      "%Function.prototype.call%": PP,
      "%Function.prototype.apply%": k8t,
      "%Object.defineProperty%": X4n,
      "%Object.getPrototypeOf%": e3n,
      "%Math.abs%": G4n,
      "%Math.floor%": Q4n,
      "%Math.max%": z4n,
      "%Math.min%": Y4n,
      "%Math.pow%": K4n,
      "%Math.round%": W4n,
      "%Math.sign%": J4n,
      "%Reflect.getPrototypeOf%": t3n
    };
  if (Lo) try {
    null.error;
  } catch (t) {
    N8t = Lo(Lo(t)), s3["%Error.prototype%"] = N8t;
  }
  var N8t,
    n3n = function t(e) {
      var r;
      if (e === "%AsyncFunction%") r = y9e("async function () {}");else if (e === "%GeneratorFunction%") r = y9e("function* () {}");else if (e === "%AsyncGeneratorFunction%") r = y9e("async function* () {}");else if (e === "%AsyncGenerator%") {
        var n = t("%AsyncGeneratorFunction%");
        n && (r = n.prototype);
      } else if (e === "%AsyncIteratorPrototype%") {
        var i = t("%AsyncGenerator%");
        i && Lo && (r = Lo(i.prototype));
      }
      return s3[e] = r, r;
    },
    D8t = {
      __proto__: null,
      "%ArrayBufferPrototype%": ["ArrayBuffer", "prototype"],
      "%ArrayPrototype%": ["Array", "prototype"],
      "%ArrayProto_entries%": ["Array", "prototype", "entries"],
      "%ArrayProto_forEach%": ["Array", "prototype", "forEach"],
      "%ArrayProto_keys%": ["Array", "prototype", "keys"],
      "%ArrayProto_values%": ["Array", "prototype", "values"],
      "%AsyncFunctionPrototype%": ["AsyncFunction", "prototype"],
      "%AsyncGenerator%": ["AsyncGeneratorFunction", "prototype"],
      "%AsyncGeneratorPrototype%": ["AsyncGeneratorFunction", "prototype", "prototype"],
      "%BooleanPrototype%": ["Boolean", "prototype"],
      "%DataViewPrototype%": ["DataView", "prototype"],
      "%DatePrototype%": ["Date", "prototype"],
      "%ErrorPrototype%": ["Error", "prototype"],
      "%EvalErrorPrototype%": ["EvalError", "prototype"],
      "%Float32ArrayPrototype%": ["Float32Array", "prototype"],
      "%Float64ArrayPrototype%": ["Float64Array", "prototype"],
      "%FunctionPrototype%": ["Function", "prototype"],
      "%Generator%": ["GeneratorFunction", "prototype"],
      "%GeneratorPrototype%": ["GeneratorFunction", "prototype", "prototype"],
      "%Int8ArrayPrototype%": ["Int8Array", "prototype"],
      "%Int16ArrayPrototype%": ["Int16Array", "prototype"],
      "%Int32ArrayPrototype%": ["Int32Array", "prototype"],
      "%JSONParse%": ["JSON", "parse"],
      "%JSONStringify%": ["JSON", "stringify"],
      "%MapPrototype%": ["Map", "prototype"],
      "%NumberPrototype%": ["Number", "prototype"],
      "%ObjectPrototype%": ["Object", "prototype"],
      "%ObjProto_toString%": ["Object", "prototype", "toString"],
      "%ObjProto_valueOf%": ["Object", "prototype", "valueOf"],
      "%PromisePrototype%": ["Promise", "prototype"],
      "%PromiseProto_then%": ["Promise", "prototype", "then"],
      "%Promise_all%": ["Promise", "all"],
      "%Promise_reject%": ["Promise", "reject"],
      "%Promise_resolve%": ["Promise", "resolve"],
      "%RangeErrorPrototype%": ["RangeError", "prototype"],
      "%ReferenceErrorPrototype%": ["ReferenceError", "prototype"],
      "%RegExpPrototype%": ["RegExp", "prototype"],
      "%SetPrototype%": ["Set", "prototype"],
      "%SharedArrayBufferPrototype%": ["SharedArrayBuffer", "prototype"],
      "%StringPrototype%": ["String", "prototype"],
      "%SymbolPrototype%": ["Symbol", "prototype"],
      "%SyntaxErrorPrototype%": ["SyntaxError", "prototype"],
      "%TypedArrayPrototype%": ["TypedArray", "prototype"],
      "%TypeErrorPrototype%": ["TypeError", "prototype"],
      "%Uint8ArrayPrototype%": ["Uint8Array", "prototype"],
      "%Uint8ClampedArrayPrototype%": ["Uint8ClampedArray", "prototype"],
      "%Uint16ArrayPrototype%": ["Uint16Array", "prototype"],
      "%Uint32ArrayPrototype%": ["Uint32Array", "prototype"],
      "%URIErrorPrototype%": ["URIError", "prototype"],
      "%WeakMapPrototype%": ["WeakMap", "prototype"],
      "%WeakSetPrototype%": ["WeakSet", "prototype"]
    },
    OP = NP(),
    qY = FY(),
    i3n = OP.call(PP, Array.prototype.concat),
    s3n = OP.call(k8t, Array.prototype.splice),
    P8t = OP.call(PP, String.prototype.replace),
    jY = OP.call(PP, String.prototype.slice),
    a3n = OP.call(PP, RegExp.prototype.exec),
    o3n = /[^%.[\]]+|\[(?:(-?\d+(?:\.\d+)?)|(["'])((?:(?!\2)[^\\]|\\.)*?)\2)\]|(?=(?:\.|\[\])(?:\.|\[\]|%$))/g,
    c3n = /\\(\\)?/g,
    u3n = function (e) {
      var r = jY(e, 0, 1),
        n = jY(e, -1);
      if (r === "%" && n !== "%") throw new mS("invalid intrinsic syntax, expected closing `%`");
      if (n === "%" && r !== "%") throw new mS("invalid intrinsic syntax, expected opening `%`");
      var i = [];
      return P8t(e, o3n, function (s, a, o, c) {
        i[i.length] = o ? P8t(c, c3n, "$1") : a || s;
      }), i;
    },
    x3n = function (e, r) {
      var n = e,
        i;
      if (qY(D8t, n) && (i = D8t[n], n = "%" + i[0] + "%"), qY(s3, n)) {
        var s = s3[n];
        if (s === pS && (s = n3n(n)), typeof s > "u" && !r) throw new hS("intrinsic " + e + " exists, but is not available. Please file an issue!");
        return {
          alias: i,
          name: n,
          value: s
        };
      }
      throw new mS("intrinsic " + e + " does not exist!");
    };
  B8t.exports = function (e, r) {
    if (typeof e != "string" || e.length === 0) throw new hS("intrinsic name must be a non-empty string");
    if (arguments.length > 1 && typeof r != "boolean") throw new hS("\"allowMissing\" argument must be a boolean");
    if (a3n(/^%?[^%]*%?$/, e) === null) throw new mS("`%` may not be present anywhere but at the beginning and end of the intrinsic name");
    var n = u3n(e),
      i = n.length > 0 ? n[0] : "",
      s = x3n("%" + i + "%", r),
      a = s.name,
      o = s.value,
      c = !1,
      u = s.alias;
    u && (i = u[0], s3n(n, i3n([0, 1], u)));
    for (var x = 1, l = !0; x < n.length; x += 1) {
      var d = n[x],
        f = jY(d, 0, 1),
        p = jY(d, -1);
      if ((f === "\"" || f === "'" || f === "`" || p === "\"" || p === "'" || p === "`") && f !== p) throw new mS("property names with quotes must have matching quotes");
      if ((d === "constructor" || !l) && (c = !0), i += "." + d, a = "%" + i + "%", qY(s3, a)) o = s3[a];else if (o != null) {
        if (!(d in o)) {
          if (!r) throw new hS("base intrinsic for " + e + " exists, but the property is not available.");
          return;
        }
        if (DP && x + 1 >= n.length) {
          var h = DP(o, d);
          l = !!h, l && "get" in h && !("originalValue" in h.get) ? o = h.get : o = o[d];
        } else l = qY(o, d), o = o[d];
        l && !c && (s3[a] = o);
      }
    }
    return o;
  };
});
var L8t = S((ZJi, M8t) => {
  "use strict";

  var l3n = d9e();
  M8t.exports = function () {
    return l3n() && !!Symbol.toStringTag;
  };
});
var F8t = S((eXi, $8t) => {
  "use strict";

  var d3n = kP(),
    U8t = d3n("%Object.defineProperty%", !0),
    f3n = L8t()(),
    p3n = FY(),
    h3n = Xy(),
    HY = f3n ? Symbol.toStringTag : null;
  $8t.exports = function (e, r) {
    var n = arguments.length > 2 && !!arguments[2] && arguments[2].force,
      i = arguments.length > 2 && !!arguments[2] && arguments[2].nonConfigurable;
    if (typeof n < "u" && typeof n != "boolean" || typeof i < "u" && typeof i != "boolean") throw new h3n("if provided, the `overrideIfSet` and `nonConfigurable` options must be booleans");
    HY && (n || !p3n(e, HY)) && (U8t ? U8t(e, HY, {
      configurable: !i,
      enumerable: !1,
      value: r,
      writable: !1
    }) : e[HY] = r);
  };
});
var j8t = S((tXi, q8t) => {
  "use strict";

  q8t.exports = function (t, e) {
    return Object.keys(e).forEach(function (r) {
      t[r] = t[r] || e[r];
    }), t;
  };
});
var G8t = S((rXi, V8t) => {
  "use strict";

  var v9e = Jwt(),
    m3n = require("util"),
    A9e = require("path"),
    g3n = require("http"),
    y3n = require("https"),
    b3n = require("url").parse,
    A3n = require("fs"),
    _3n = require("stream").Stream,
    E3n = require("crypto"),
    _9e = nCt(),
    v3n = ACt(),
    I3n = F8t(),
    Zy = FY(),
    E9e = j8t();
  function H8t(t) {
    return String(t).replace(/\r/g, "%0D").replace(/\n/g, "%0A").replace(/"/g, "%22");
  }
  function Jn(t) {
    if (!(this instanceof Jn)) return new Jn(t);
    this._overheadLength = 0, this._valueLength = 0, this._valuesToMeasure = [], v9e.call(this), t = t || {};
    for (var e in t) this[e] = t[e];
  }
  m3n.inherits(Jn, v9e);
  Jn.LINE_BREAK = `\r
`;
  Jn.DEFAULT_CONTENT_TYPE = "application/octet-stream";
  Jn.prototype.append = function (t, e, r) {
    r = r || {}, typeof r == "string" && (r = {
      filename: r
    });
    var n = v9e.prototype.append.bind(this);
    if ((typeof e == "number" || e == null) && (e = String(e)), Array.isArray(e)) {
      this._error(new Error("Arrays are not supported."));
      return;
    }
    var i = this._multiPartHeader(t, e, r),
      s = this._multiPartFooter();
    n(i), n(e), n(s), this._trackLength(i, e, r);
  };
  Jn.prototype._trackLength = function (t, e, r) {
    var n = 0;
    r.knownLength != null ? n += Number(r.knownLength) : Buffer.isBuffer(e) ? n = e.length : typeof e == "string" && (n = Buffer.byteLength(e)), this._valueLength += n, this._overheadLength += Buffer.byteLength(t) + Jn.LINE_BREAK.length, !(!e || !e.path && !(e.readable && Zy(e, "httpVersion")) && !(e instanceof _3n)) && (r.knownLength || this._valuesToMeasure.push(e));
  };
  Jn.prototype._lengthRetriever = function (t, e) {
    Zy(t, "fd") ? t.end != null && t.end != 1 / 0 && t.start != null ? e(null, t.end + 1 - (t.start ? t.start : 0)) : A3n.stat(t.path, function (r, n) {
      if (r) {
        e(r);
        return;
      }
      var i = n.size - (t.start ? t.start : 0);
      e(null, i);
    }) : Zy(t, "httpVersion") ? e(null, Number(t.headers["content-length"])) : Zy(t, "httpModule") ? (t.on("response", function (r) {
      t.pause(), e(null, Number(r.headers["content-length"]));
    }), t.resume()) : e("Unknown stream");
  };
  Jn.prototype._multiPartHeader = function (t, e, r) {
    if (typeof r.header == "string") return r.header;
    var n = this._getContentDisposition(e, r),
      i = this._getContentType(e, r),
      s = "",
      a = {
        "Content-Disposition": ["form-data", "name=\"" + H8t(t) + "\""].concat(n || []),
        "Content-Type": [].concat(i || [])
      };
    typeof r.header == "object" && E9e(a, r.header);
    var o;
    for (var c in a) if (Zy(a, c)) {
      if (o = a[c], o == null) continue;
      Array.isArray(o) || (o = [o]), o.length && (s += c + ": " + o.join("; ") + Jn.LINE_BREAK);
    }
    return "--" + this.getBoundary() + Jn.LINE_BREAK + s + Jn.LINE_BREAK;
  };
  Jn.prototype._getContentDisposition = function (t, e) {
    var r;
    if (typeof e.filepath == "string" ? r = A9e.normalize(e.filepath).replace(/\\/g, "/") : e.filename || t && (t.name || t.path) ? r = A9e.basename(e.filename || t && (t.name || t.path)) : t && t.readable && Zy(t, "httpVersion") && (r = A9e.basename(t.client._httpMessage.path || "")), r) return "filename=\"" + H8t(r) + "\"";
  };
  Jn.prototype._getContentType = function (t, e) {
    var r = e.contentType;
    return !r && t && t.name && (r = _9e.lookup(t.name)), !r && t && t.path && (r = _9e.lookup(t.path)), !r && t && t.readable && Zy(t, "httpVersion") && (r = t.headers["content-type"]), !r && (e.filepath || e.filename) && (r = _9e.lookup(e.filepath || e.filename)), !r && t && typeof t == "object" && (r = Jn.DEFAULT_CONTENT_TYPE), r;
  };
  Jn.prototype._multiPartFooter = function () {
    return function (t) {
      var e = Jn.LINE_BREAK,
        r = this._streams.length === 0;
      r && (e += this._lastBoundary()), t(e);
    }.bind(this);
  };
  Jn.prototype._lastBoundary = function () {
    return "--" + this.getBoundary() + "--" + Jn.LINE_BREAK;
  };
  Jn.prototype.getHeaders = function (t) {
    var e,
      r = {
        "content-type": "multipart/form-data; boundary=" + this.getBoundary()
      };
    for (e in t) Zy(t, e) && (r[e.toLowerCase()] = t[e]);
    return r;
  };
  Jn.prototype.setBoundary = function (t) {
    if (typeof t != "string") throw new TypeError("FormData boundary must be a string");
    this._boundary = t;
  };
  Jn.prototype.getBoundary = function () {
    return this._boundary || this._generateBoundary(), this._boundary;
  };
  Jn.prototype.getBuffer = function () {
    for (var t = new Buffer.alloc(0), e = this.getBoundary(), r = 0, n = this._streams.length; r < n; r++) typeof this._streams[r] != "function" && (Buffer.isBuffer(this._streams[r]) ? t = Buffer.concat([t, this._streams[r]]) : t = Buffer.concat([t, Buffer.from(this._streams[r])]), (typeof this._streams[r] != "string" || this._streams[r].substring(2, e.length + 2) !== e) && (t = Buffer.concat([t, Buffer.from(Jn.LINE_BREAK)])));
    return Buffer.concat([t, Buffer.from(this._lastBoundary())]);
  };
  Jn.prototype._generateBoundary = function () {
    this._boundary = "--------------------------" + E3n.randomBytes(12).toString("hex");
  };
  Jn.prototype.getLengthSync = function () {
    var t = this._overheadLength + this._valueLength;
    return this._streams.length && (t += this._lastBoundary().length), this.hasKnownLength() || this._error(new Error("Cannot calculate proper length in synchronous way.")), t;
  };
  Jn.prototype.hasKnownLength = function () {
    var t = !0;
    return this._valuesToMeasure.length && (t = !1), t;
  };
  Jn.prototype.getLength = function (t) {
    var e = this._overheadLength + this._valueLength;
    if (this._streams.length && (e += this._lastBoundary().length), !this._valuesToMeasure.length) {
      process.nextTick(t.bind(this, null, e));
      return;
    }
    v3n.parallel(this._valuesToMeasure, this._lengthRetriever, function (r, n) {
      if (r) {
        t(r);
        return;
      }
      n.forEach(function (i) {
        e += i;
      }), t(null, e);
    });
  };
  Jn.prototype.submit = function (t, e) {
    var r,
      n,
      i = {
        method: "post"
      };
    return typeof t == "string" ? (t = b3n(t), n = E9e({
      port: t.port,
      path: t.pathname,
      host: t.hostname,
      protocol: t.protocol
    }, i)) : (n = E9e(t, i), n.port || (n.port = n.protocol === "https:" ? 443 : 80)), n.headers = this.getHeaders(t.headers), n.protocol === "https:" ? r = y3n.request(n) : r = g3n.request(n), this.getLength(function (s, a) {
      if (s && s !== "Unknown stream") {
        this._error(s);
        return;
      }
      if (a && r.setHeader("Content-Length", a), this.pipe(r), e) {
        var o,
          c = function (u, x) {
            return r.removeListener("error", c), r.removeListener("response", o), e.call(this, u, x);
          };
        o = c.bind(this, null), r.on("error", c), r.on("response", o);
      }
    }.bind(this)), r;
  };
  Jn.prototype._error = function (t) {
    this.error || (this.error = t, this.pause(), this.emit("error", t));
  };
  Jn.prototype.toString = function () {
    return "[object FormData]";
  };
  I3n(Jn.prototype, "FormData");
  V8t.exports = Jn;
});
var u9t = S((rZi, c9t) => {
  var bS = 1e3,
    AS = bS * 60,
    _S = AS * 60,
    c3 = _S * 24,
    Q3n = c3 * 7,
    z3n = c3 * 365.25;
  c9t.exports = function (t, e) {
    e = e || {};
    var r = typeof t;
    if (r === "string" && t.length > 0) return Y3n(t);
    if (r === "number" && isFinite(t)) return e.long ? W3n(t) : K3n(t);
    throw new Error("val is not a non-empty string or a valid number. val=" + JSON.stringify(t));
  };
  function Y3n(t) {
    if (t = String(t), !(t.length > 100)) {
      var e = /^(-?(?:\d+)?\.?\d+) *(milliseconds?|msecs?|ms|seconds?|secs?|s|minutes?|mins?|m|hours?|hrs?|h|days?|d|weeks?|w|years?|yrs?|y)?$/i.exec(t);
      if (e) {
        var r = parseFloat(e[1]),
          n = (e[2] || "ms").toLowerCase();
        switch (n) {
          case "years":
          case "year":
          case "yrs":
          case "yr":
          case "y":
            return r * z3n;
          case "weeks":
          case "week":
          case "w":
            return r * Q3n;
          case "days":
          case "day":
          case "d":
            return r * c3;
          case "hours":
          case "hour":
          case "hrs":
          case "hr":
          case "h":
            return r * _S;
          case "minutes":
          case "minute":
          case "mins":
          case "min":
          case "m":
            return r * AS;
          case "seconds":
          case "second":
          case "secs":
          case "sec":
          case "s":
            return r * bS;
          case "milliseconds":
          case "millisecond":
          case "msecs":
          case "msec":
          case "ms":
            return r;
          default:
            return;
        }
      }
    }
  }
  function K3n(t) {
    var e = Math.abs(t);
    return e >= c3 ? Math.round(t / c3) + "d" : e >= _S ? Math.round(t / _S) + "h" : e >= AS ? Math.round(t / AS) + "m" : e >= bS ? Math.round(t / bS) + "s" : t + "ms";
  }
  function W3n(t) {
    var e = Math.abs(t);
    return e >= c3 ? zY(t, e, c3, "day") : e >= _S ? zY(t, e, _S, "hour") : e >= AS ? zY(t, e, AS, "minute") : e >= bS ? zY(t, e, bS, "second") : t + " ms";
  }
  function zY(t, e, r, n) {
    var i = e >= r * 1.5;
    return Math.round(t / r) + " " + n + (i ? "s" : "");
  }
});
var $9e = S((nZi, x9t) => {
  function J3n(t) {
    r.debug = r, r.default = r, r.coerce = c, r.disable = a, r.enable = i, r.enabled = o, r.humanize = u9t(), r.destroy = u, Object.keys(t).forEach(x => {
      r[x] = t[x];
    }), r.names = [], r.skips = [], r.formatters = {};
    function e(x) {
      let l = 0;
      for (let d = 0; d < x.length; d++) l = (l << 5) - l + x.charCodeAt(d), l |= 0;
      return r.colors[Math.abs(l) % r.colors.length];
    }
    r.selectColor = e;
    function r(x) {
      let l,
        d = null,
        f,
        p;
      function h(...m) {
        if (!h.enabled) return;
        let g = h,
          y = Number(new Date()),
          b = y - (l || y);
        g.diff = b, g.prev = l, g.curr = y, l = y, m[0] = r.coerce(m[0]), typeof m[0] != "string" && m.unshift("%O");
        let A = 0;
        m[0] = m[0].replace(/%([a-zA-Z%])/g, (I, w) => {
          if (I === "%%") return "%";
          A++;
          let C = r.formatters[w];
          if (typeof C == "function") {
            let R = m[A];
            I = C.call(g, R), m.splice(A, 1), A--;
          }
          return I;
        }), r.formatArgs.call(g, m), (g.log || r.log).apply(g, m);
      }
      return h.namespace = x, h.useColors = r.useColors(), h.color = r.selectColor(x), h.extend = n, h.destroy = r.destroy, Object.defineProperty(h, "enabled", {
        enumerable: !0,
        configurable: !1,
        get: () => d !== null ? d : (f !== r.namespaces && (f = r.namespaces, p = r.enabled(x)), p),
        set: m => {
          d = m;
        }
      }), typeof r.init == "function" && r.init(h), h;
    }
    function n(x, l) {
      let d = r(this.namespace + (typeof l > "u" ? ":" : l) + x);
      return d.log = this.log, d;
    }
    function i(x) {
      r.save(x), r.namespaces = x, r.names = [], r.skips = [];
      let l = (typeof x == "string" ? x : "").trim().replace(/\s+/g, ",").split(",").filter(Boolean);
      for (let d of l) d[0] === "-" ? r.skips.push(d.slice(1)) : r.names.push(d);
    }
    function s(x, l) {
      let d = 0,
        f = 0,
        p = -1,
        h = 0;
      for (; d < x.length;) if (f < l.length && (l[f] === x[d] || l[f] === "*")) l[f] === "*" ? (p = f, h = d, f++) : (d++, f++);else if (p !== -1) f = p + 1, h++, d = h;else return !1;
      for (; f < l.length && l[f] === "*";) f++;
      return f === l.length;
    }
    function a() {
      let x = [...r.names, ...r.skips.map(l => "-" + l)].join(",");
      return r.enable(""), x;
    }
    function o(x) {
      for (let l of r.skips) if (s(x, l)) return !1;
      for (let l of r.names) if (s(x, l)) return !0;
      return !1;
    }
    function c(x) {
      return x instanceof Error ? x.stack || x.message : x;
    }
    function u() {
      console.warn("Instance method `debug.destroy()` is deprecated and no longer does anything. It will be removed in the next major version of `debug`.");
    }
    return r.enable(r.load()), r;
  }
  x9t.exports = J3n;
});
var l9t = S((lx, YY) => {
  lx.formatArgs = Z3n;
  lx.save = e_n;
  lx.load = t_n;
  lx.useColors = X3n;
  lx.storage = r_n();
  lx.destroy = (() => {
    let t = !1;
    return () => {
      t || (t = !0, console.warn("Instance method `debug.destroy()` is deprecated and no longer does anything. It will be removed in the next major version of `debug`."));
    };
  })();
  lx.colors = ["#0000CC", "#0000FF", "#0033CC", "#0033FF", "#0066CC", "#0066FF", "#0099CC", "#0099FF", "#00CC00", "#00CC33", "#00CC66", "#00CC99", "#00CCCC", "#00CCFF", "#3300CC", "#3300FF", "#3333CC", "#3333FF", "#3366CC", "#3366FF", "#3399CC", "#3399FF", "#33CC00", "#33CC33", "#33CC66", "#33CC99", "#33CCCC", "#33CCFF", "#6600CC", "#6600FF", "#6633CC", "#6633FF", "#66CC00", "#66CC33", "#9900CC", "#9900FF", "#9933CC", "#9933FF", "#99CC00", "#99CC33", "#CC0000", "#CC0033", "#CC0066", "#CC0099", "#CC00CC", "#CC00FF", "#CC3300", "#CC3333", "#CC3366", "#CC3399", "#CC33CC", "#CC33FF", "#CC6600", "#CC6633", "#CC9900", "#CC9933", "#CCCC00", "#CCCC33", "#FF0000", "#FF0033", "#FF0066", "#FF0099", "#FF00CC", "#FF00FF", "#FF3300", "#FF3333", "#FF3366", "#FF3399", "#FF33CC", "#FF33FF", "#FF6600", "#FF6633", "#FF9900", "#FF9933", "#FFCC00", "#FFCC33"];
  function X3n() {
    if (typeof window < "u" && window.process && (window.process.type === "renderer" || window.process.__nwjs)) return !0;
    if (typeof navigator < "u" && navigator.userAgent && navigator.userAgent.toLowerCase().match(/(edge|trident)\/(\d+)/)) return !1;
    let t;
    return typeof document < "u" && document.documentElement && document.documentElement.style && document.documentElement.style.WebkitAppearance || typeof window < "u" && window.console && (window.console.firebug || window.console.exception && window.console.table) || typeof navigator < "u" && navigator.userAgent && (t = navigator.userAgent.toLowerCase().match(/firefox\/(\d+)/)) && parseInt(t[1], 10) >= 31 || typeof navigator < "u" && navigator.userAgent && navigator.userAgent.toLowerCase().match(/applewebkit\/(\d+)/);
  }
  function Z3n(t) {
    if (t[0] = (this.useColors ? "%c" : "") + this.namespace + (this.useColors ? " %c" : " ") + t[0] + (this.useColors ? "%c " : " ") + "+" + YY.exports.humanize(this.diff), !this.useColors) return;
    let e = "color: " + this.color;
    t.splice(1, 0, e, "color: inherit");
    let r = 0,
      n = 0;
    t[0].replace(/%[a-zA-Z%]/g, i => {
      i !== "%%" && (r++, i === "%c" && (n = r));
    }), t.splice(n, 0, e);
  }
  lx.log = console.debug || console.log || (() => {});
  function e_n(t) {
    try {
      t ? lx.storage.setItem("debug", t) : lx.storage.removeItem("debug");
    } catch {}
  }
  function t_n() {
    let t;
    try {
      t = lx.storage.getItem("debug") || lx.storage.getItem("DEBUG");
    } catch {}
    return !t && typeof process < "u" && "env" in process && (t = process.env.DEBUG), t;
  }
  function r_n() {
    try {
      return localStorage;
    } catch {}
  }
  YY.exports = $9e()(lx);
  var {
    formatters: n_n
  } = YY.exports;
  n_n.j = function (t) {
    try {
      return JSON.stringify(t);
    } catch (e) {
      return "[UnexpectedJSONParseError]: " + e.message;
    }
  };
});
var f9t = S((Uo, WY) => {
  var i_n = require("tty"),
    KY = require("util");
  Uo.init = l_n;
  Uo.log = c_n;
  Uo.formatArgs = a_n;
  Uo.save = u_n;
  Uo.load = x_n;
  Uo.useColors = s_n;
  Uo.destroy = KY.deprecate(() => {}, "Instance method `debug.destroy()` is deprecated and no longer does anything. It will be removed in the next major version of `debug`.");
  Uo.colors = [6, 2, 3, 4, 5, 1];
  try {
    let t = require("supports-color");
    t && (t.stderr || t).level >= 2 && (Uo.colors = [20, 21, 26, 27, 32, 33, 38, 39, 40, 41, 42, 43, 44, 45, 56, 57, 62, 63, 68, 69, 74, 75, 76, 77, 78, 79, 80, 81, 92, 93, 98, 99, 112, 113, 128, 129, 134, 135, 148, 149, 160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 178, 179, 184, 185, 196, 197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207, 208, 209, 214, 215, 220, 221]);
  } catch {}
  Uo.inspectOpts = Object.keys(process.env).filter(t => /^debug_/i.test(t)).reduce((t, e) => {
    let r = e.substring(6).toLowerCase().replace(/_([a-z])/g, (i, s) => s.toUpperCase()),
      n = process.env[e];
    return /^(yes|on|true|enabled)$/i.test(n) ? n = !0 : /^(no|off|false|disabled)$/i.test(n) ? n = !1 : n === "null" ? n = null : n = Number(n), t[r] = n, t;
  }, {});
  function s_n() {
    return "colors" in Uo.inspectOpts ? !!Uo.inspectOpts.colors : i_n.isatty(process.stderr.fd);
  }
  function a_n(t) {
    let {
      namespace: e,
      useColors: r
    } = this;
    if (r) {
      let n = this.color,
        i = "[3" + (n < 8 ? n : "8;5;" + n),
        s = `  ${i};1m${e} \x1B[0m`;
      t[0] = s + t[0].split(`
`).join(`
` + s), t.push(i + "m+" + WY.exports.humanize(this.diff) + "[0m");
    } else t[0] = o_n() + e + " " + t[0];
  }
  function o_n() {
    return Uo.inspectOpts.hideDate ? "" : new Date().toISOString() + " ";
  }
  function c_n(...t) {
    return process.stderr.write(KY.formatWithOptions(Uo.inspectOpts, ...t) + `
`);
  }
  function u_n(t) {
    t ? process.env.DEBUG = t : delete process.env.DEBUG;
  }
  function x_n() {
    return process.env.DEBUG;
  }
  function l_n(t) {
    t.inspectOpts = {};
    let e = Object.keys(Uo.inspectOpts);
    for (let r = 0; r < e.length; r++) t.inspectOpts[e[r]] = Uo.inspectOpts[e[r]];
  }
  WY.exports = $9e()(Uo);
  var {
    formatters: d9t
  } = WY.exports;
  d9t.o = function (t) {
    return this.inspectOpts.colors = this.useColors, KY.inspect(t, this.inspectOpts).split(`
`).map(e => e.trim()).join(" ");
  };
  d9t.O = function (t) {
    return this.inspectOpts.colors = this.useColors, KY.inspect(t, this.inspectOpts);
  };
});
var LP = S((iZi, F9e) => {
  typeof process > "u" || process.type === "renderer" || process.browser === !0 || process.__nwjs ? F9e.exports = l9t() : F9e.exports = f9t();
});
var p9t = S(q9e => {
  "use strict";

  Object.defineProperty(q9e, "__esModule", {
    value: !0
  });
  function d_n(t) {
    return function (e, r) {
      return new Promise((n, i) => {
        t.call(this, e, r, (s, a) => {
          s ? i(s) : n(a);
        });
      });
    };
  }
  q9e.default = d_n;
});
var g9t = S((H9e, m9t) => {
  "use strict";

  var h9t = H9e && H9e.__importDefault || function (t) {
      return t && t.__esModule ? t : {
        default: t
      };
    },
    f_n = require("events"),
    p_n = h9t(LP()),
    h_n = h9t(p9t()),
    UP = p_n.default("agent-base");
  function m_n(t) {
    return !!t && typeof t.addRequest == "function";
  }
  function j9e() {
    let {
      stack: t
    } = new Error();
    return typeof t != "string" ? !1 : t.split(`
`).some(e => e.indexOf("(https.js:") !== -1 || e.indexOf("node:https:") !== -1);
  }
  function JY(t, e) {
    return new JY.Agent(t, e);
  }
  (function (t) {
    class e extends f_n.EventEmitter {
      constructor(n, i) {
        super();
        let s = i;
        typeof n == "function" ? this.callback = n : n && (s = n), this.timeout = null, s && typeof s.timeout == "number" && (this.timeout = s.timeout), this.maxFreeSockets = 1, this.maxSockets = 1, this.maxTotalSockets = 1 / 0, this.sockets = {}, this.freeSockets = {}, this.requests = {}, this.options = {};
      }
      get defaultPort() {
        return typeof this.explicitDefaultPort == "number" ? this.explicitDefaultPort : j9e() ? 443 : 80;
      }
      set defaultPort(n) {
        this.explicitDefaultPort = n;
      }
      get protocol() {
        return typeof this.explicitProtocol == "string" ? this.explicitProtocol : j9e() ? "https:" : "http:";
      }
      set protocol(n) {
        this.explicitProtocol = n;
      }
      callback(n, i, s) {
        throw new Error("\"agent-base\" has no default implementation, you must subclass and override `callback()`");
      }
      addRequest(n, i) {
        let s = Object.assign({}, i);
        typeof s.secureEndpoint != "boolean" && (s.secureEndpoint = j9e()), s.host == null && (s.host = "localhost"), s.port == null && (s.port = s.secureEndpoint ? 443 : 80), s.protocol == null && (s.protocol = s.secureEndpoint ? "https:" : "http:"), s.host && s.path && delete s.path, delete s.agent, delete s.hostname, delete s._defaultAgent, delete s.defaultPort, delete s.createConnection, n._last = !0, n.shouldKeepAlive = !1;
        let a = !1,
          o = null,
          c = s.timeout || this.timeout,
          u = f => {
            n._hadError || (n.emit("error", f), n._hadError = !0);
          },
          x = () => {
            o = null, a = !0;
            let f = new Error(`A "socket" was not created for HTTP request before ${c}ms`);
            f.code = "ETIMEOUT", u(f);
          },
          l = f => {
            a || (o !== null && (clearTimeout(o), o = null), u(f));
          },
          d = f => {
            if (a) return;
            if (o != null && (clearTimeout(o), o = null), m_n(f)) {
              UP("Callback returned another Agent instance %o", f.constructor.name), f.addRequest(n, s);
              return;
            }
            if (f) {
              f.once("free", () => {
                this.freeSocket(f, s);
              }), n.onSocket(f);
              return;
            }
            let p = new Error(`no Duplex stream was returned to agent-base for \`${n.method} ${n.path}\``);
            u(p);
          };
        if (typeof this.callback != "function") {
          u(new Error("`callback` is not defined"));
          return;
        }
        this.promisifiedCallback || (this.callback.length >= 3 ? (UP("Converting legacy callback function to promise"), this.promisifiedCallback = h_n.default(this.callback)) : this.promisifiedCallback = this.callback), typeof c == "number" && c > 0 && (o = setTimeout(x, c)), "port" in s && typeof s.port != "number" && (s.port = Number(s.port));
        try {
          UP("Resolving socket for %o request: %o", s.protocol, `${n.method} ${n.path}`), Promise.resolve(this.promisifiedCallback(n, s)).then(d, l);
        } catch (f) {
          Promise.reject(f).catch(l);
        }
      }
      freeSocket(n, i) {
        UP("Freeing socket %o %o", n.constructor.name, i), n.destroy();
      }
      destroy() {
        UP("Destroying agent %o", this.constructor.name);
      }
    }
    t.Agent = e, t.prototype = t.Agent.prototype;
  })(JY || (JY = {}));
  m9t.exports = JY;
});
var y9t = S(FP => {
  "use strict";

  var g_n = FP && FP.__importDefault || function (t) {
    return t && t.__esModule ? t : {
      default: t
    };
  };
  Object.defineProperty(FP, "__esModule", {
    value: !0
  });
  var y_n = g_n(LP()),
    $P = y_n.default("https-proxy-agent:parse-proxy-response");
  function b_n(t) {
    return new Promise((e, r) => {
      let n = 0,
        i = [];
      function s() {
        let l = t.read();
        l ? x(l) : t.once("readable", s);
      }
      function a() {
        t.removeListener("end", c), t.removeListener("error", u), t.removeListener("close", o), t.removeListener("readable", s);
      }
      function o(l) {
        $P("onclose had error %o", l);
      }
      function c() {
        $P("onend");
      }
      function u(l) {
        a(), $P("onerror %o", l), r(l);
      }
      function x(l) {
        i.push(l), n += l.length;
        let d = Buffer.concat(i, n);
        if (d.indexOf(`\r
\r
`) === -1) {
          $P("have not received end of HTTP headers yet..."), s();
          return;
        }
        let p = d.toString("ascii", 0, d.indexOf(`\r
`)),
          h = +p.split(" ")[1];
        $P("got proxy server response: %o", p), e({
          statusCode: h,
          buffered: d
        });
      }
      t.on("error", u), t.on("close", o), t.on("end", c), s();
    });
  }
  FP.default = b_n;
});
var _9t = S(u3 => {
  "use strict";

  var A_n = u3 && u3.__awaiter || function (t, e, r, n) {
      function i(s) {
        return s instanceof r ? s : new r(function (a) {
          a(s);
        });
      }
      return new (r || (r = Promise))(function (s, a) {
        function o(x) {
          try {
            u(n.next(x));
          } catch (l) {
            a(l);
          }
        }
        function c(x) {
          try {
            u(n.throw(x));
          } catch (l) {
            a(l);
          }
        }
        function u(x) {
          x.done ? s(x.value) : i(x.value).then(o, c);
        }
        u((n = n.apply(t, e || [])).next());
      });
    },
    ES = u3 && u3.__importDefault || function (t) {
      return t && t.__esModule ? t : {
        default: t
      };
    };
  Object.defineProperty(u3, "__esModule", {
    value: !0
  });
  var b9t = ES(require("net")),
    A9t = ES(require("tls")),
    __n = ES(require("url")),
    E_n = ES(require("assert")),
    v_n = ES(LP()),
    I_n = g9t(),
    S_n = ES(y9t()),
    qP = v_n.default("https-proxy-agent:agent"),
    V9e = class extends I_n.Agent {
      constructor(e) {
        let r;
        if (typeof e == "string" ? r = __n.default.parse(e) : r = e, !r) throw new Error("an HTTP(S) proxy server `host` and `port` must be specified!");
        qP("creating new HttpsProxyAgent instance: %o", r), super(r);
        let n = Object.assign({}, r);
        this.secureProxy = r.secureProxy || T_n(n.protocol), n.host = n.hostname || n.host, typeof n.port == "string" && (n.port = parseInt(n.port, 10)), !n.port && n.host && (n.port = this.secureProxy ? 443 : 80), this.secureProxy && !("ALPNProtocols" in n) && (n.ALPNProtocols = ["http 1.1"]), n.host && n.path && (delete n.path, delete n.pathname), this.proxy = n;
      }
      callback(e, r) {
        return A_n(this, void 0, void 0, function* () {
          let {
              proxy: n,
              secureProxy: i
            } = this,
            s;
          i ? (qP("Creating `tls.Socket`: %o", n), s = A9t.default.connect(n)) : (qP("Creating `net.Socket`: %o", n), s = b9t.default.connect(n));
          let a = Object.assign({}, n.headers),
            c = `CONNECT ${`${r.host}:${r.port}`} HTTP/1.1\r
`;
          n.auth && (a["Proxy-Authorization"] = `Basic ${Buffer.from(n.auth).toString("base64")}`);
          let {
            host: u,
            port: x,
            secureEndpoint: l
          } = r;
          C_n(x, l) || (u += `:${x}`), a.Host = u, a.Connection = "close";
          for (let m of Object.keys(a)) c += `${m}: ${a[m]}\r
`;
          let d = S_n.default(s);
          s.write(`${c}\r
`);
          let {
            statusCode: f,
            buffered: p
          } = yield d;
          if (f === 200) {
            if (e.once("socket", w_n), r.secureEndpoint) {
              qP("Upgrading socket connection to TLS");
              let m = r.servername || r.host;
              return A9t.default.connect(Object.assign(Object.assign({}, R_n(r, "host", "hostname", "path", "port")), {
                socket: s,
                servername: m
              }));
            }
            return s;
          }
          s.destroy();
          let h = new b9t.default.Socket({
            writable: !1
          });
          return h.readable = !0, e.once("socket", m => {
            qP("replaying proxy buffer for failed request"), E_n.default(m.listenerCount("data") > 0), m.push(p), m.push(null);
          }), h;
        });
      }
    };
  u3.default = V9e;
  function w_n(t) {
    t.resume();
  }
  function C_n(t, e) {
    return !!(!e && t === 80 || e && t === 443);
  }
  function T_n(t) {
    return typeof t == "string" ? /^https:?$/i.test(t) : !1;
  }
  function R_n(t, ...e) {
    let r = {},
      n;
    for (n in t) e.includes(n) || (r[n] = t[n]);
    return r;
  }
});
var v9t = S((z9e, E9t) => {
  "use strict";

  var N_n = z9e && z9e.__importDefault || function (t) {
      return t && t.__esModule ? t : {
        default: t
      };
    },
    G9e = N_n(_9t());
  function Q9e(t) {
    return new G9e.default(t);
  }
  (function (t) {
    t.HttpsProxyAgent = G9e.default, t.prototype = G9e.default.prototype;
  })(Q9e || (Q9e = {}));
  E9t.exports = Q9e;
});
var S9t = S((cZi, I9t) => {
  var jP;
  I9t.exports = function () {
    if (!jP) {
      try {
        jP = LP()("follow-redirects");
      } catch {}
      typeof jP != "function" && (jP = function () {});
    }
    jP.apply(null, arguments);
  };
});
var N9t = S((uZi, sTe) => {
  var VP = require("url"),
    HP = VP.URL,
    D_n = require("http"),
    P_n = require("https"),
    X9e = require("stream").Writable,
    Z9e = require("assert"),
    w9t = S9t();
  (function () {
    var e = typeof process < "u",
      r = typeof window < "u" && typeof document < "u",
      n = l3(Error.captureStackTrace);
    !e && (r || !n) && console.warn("The follow-redirects package should be excluded from browser builds.");
  })();
  var eTe = !1;
  try {
    Z9e(new HP(""));
  } catch (t) {
    eTe = t.code === "ERR_INVALID_URL";
  }
  var O_n = ["Authorization", "Proxy-Authorization", "Cookie"],
    k_n = ["auth", "host", "hostname", "href", "path", "pathname", "port", "protocol", "query", "search", "hash"],
    tTe = ["abort", "aborted", "connect", "error", "socket", "timeout"],
    rTe = Object.create(null);
  tTe.forEach(function (t) {
    rTe[t] = function (e, r, n) {
      this._redirectable.emit(t, e, r, n);
    };
  });
  var K9e = GP("ERR_INVALID_URL", "Invalid URL", TypeError),
    W9e = GP("ERR_FR_REDIRECTION_FAILURE", "Redirected request failed"),
    B_n = GP("ERR_FR_TOO_MANY_REDIRECTS", "Maximum number of redirects exceeded", W9e),
    M_n = GP("ERR_FR_MAX_BODY_LENGTH_EXCEEDED", "Request body larger than maxBodyLength limit"),
    L_n = GP("ERR_STREAM_WRITE_AFTER_END", "write after end"),
    U_n = X9e.prototype.destroy || T9t;
  function dx(t, e) {
    X9e.call(this), this._sanitizeOptions(t), this._options = t, this._ended = !1, this._ending = !1, this._redirectCount = 0, this._redirects = [], this._requestBodyLength = 0, this._requestBodyBuffers = [], e && this.on("response", e);
    var r = this;
    this._onNativeResponse = function (n) {
      try {
        r._processResponse(n);
      } catch (i) {
        r.emit("error", i instanceof W9e ? i : new W9e({
          cause: i
        }));
      }
    }, this._headerFilter = new RegExp("^(?:" + O_n.concat(t.sensitiveHeaders).map(V_n).join("|") + ")$", "i"), this._performRequest();
  }
  dx.prototype = Object.create(X9e.prototype);
  dx.prototype.abort = function () {
    iTe(this._currentRequest), this._currentRequest.abort(), this.emit("abort");
  };
  dx.prototype.destroy = function (t) {
    return iTe(this._currentRequest, t), U_n.call(this, t), this;
  };
  dx.prototype.write = function (t, e, r) {
    if (this._ending) throw new L_n();
    if (!x3(t) && !j_n(t)) throw new TypeError("data should be a string, Buffer or Uint8Array");
    if (l3(e) && (r = e, e = null), t.length === 0) {
      r && r();
      return;
    }
    this._requestBodyLength + t.length <= this._options.maxBodyLength ? (this._requestBodyLength += t.length, this._requestBodyBuffers.push({
      data: t,
      encoding: e
    }), this._currentRequest.write(t, e, r)) : (this.emit("error", new M_n()), this.abort());
  };
  dx.prototype.end = function (t, e, r) {
    if (l3(t) ? (r = t, t = e = null) : l3(e) && (r = e, e = null), !t) this._ended = this._ending = !0, this._currentRequest.end(null, null, r);else {
      var n = this,
        i = this._currentRequest;
      this.write(t, e, function () {
        n._ended = !0, i.end(null, null, r);
      }), this._ending = !0;
    }
  };
  dx.prototype.setHeader = function (t, e) {
    this._options.headers[t] = e, this._currentRequest.setHeader(t, e);
  };
  dx.prototype.removeHeader = function (t) {
    delete this._options.headers[t], this._currentRequest.removeHeader(t);
  };
  dx.prototype.setTimeout = function (t, e) {
    var r = this;
    function n(a) {
      a.setTimeout(t), a.removeListener("timeout", a.destroy), a.addListener("timeout", a.destroy);
    }
    function i(a) {
      r._timeout && clearTimeout(r._timeout), r._timeout = setTimeout(function () {
        r.emit("timeout"), s();
      }, t), n(a);
    }
    function s() {
      r._timeout && (clearTimeout(r._timeout), r._timeout = null), r.removeListener("abort", s), r.removeListener("error", s), r.removeListener("response", s), r.removeListener("close", s), e && r.removeListener("timeout", e), r.socket || r._currentRequest.removeListener("socket", i);
    }
    return e && this.on("timeout", e), this.socket ? i(this.socket) : this._currentRequest.once("socket", i), this.on("socket", n), this.on("abort", s), this.on("error", s), this.on("response", s), this.on("close", s), this;
  };
  ["flushHeaders", "getHeader", "setNoDelay", "setSocketKeepAlive"].forEach(function (t) {
    dx.prototype[t] = function (e, r) {
      return this._currentRequest[t](e, r);
    };
  });
  ["aborted", "connection", "socket"].forEach(function (t) {
    Object.defineProperty(dx.prototype, t, {
      get: function () {
        return this._currentRequest[t];
      }
    });
  });
  dx.prototype._sanitizeOptions = function (t) {
    if (t.headers || (t.headers = {}), q_n(t.sensitiveHeaders) || (t.sensitiveHeaders = []), t.host && (t.hostname || (t.hostname = t.host), delete t.host), !t.pathname && t.path) {
      var e = t.path.indexOf("?");
      e < 0 ? t.pathname = t.path : (t.pathname = t.path.substring(0, e), t.search = t.path.substring(e));
    }
  };
  dx.prototype._performRequest = function () {
    var t = this._options.protocol,
      e = this._options.nativeProtocols[t];
    if (!e) throw new TypeError("Unsupported protocol " + t);
    if (this._options.agents) {
      var r = t.slice(0, -1);
      this._options.agent = this._options.agents[r];
    }
    var n = this._currentRequest = e.request(this._options, this._onNativeResponse);
    n._redirectable = this;
    for (var i of tTe) n.on(i, rTe[i]);
    if (this._currentUrl = /^\//.test(this._options.path) ? VP.format(this._options) : this._options.path, this._isRedirect) {
      var s = 0,
        a = this,
        o = this._requestBodyBuffers;
      (function c(u) {
        if (n === a._currentRequest) if (u) a.emit("error", u);else if (s < o.length) {
          var x = o[s++];
          n.finished || n.write(x.data, x.encoding, c);
        } else a._ended && n.end();
      })();
    }
  };
  dx.prototype._processResponse = function (t) {
    var e = t.statusCode;
    this._options.trackRedirects && this._redirects.push({
      url: this._currentUrl,
      headers: t.headers,
      statusCode: e
    });
    var r = t.headers.location;
    if (!r || this._options.followRedirects === !1 || e < 300 || e >= 400) {
      t.responseUrl = this._currentUrl, t.redirects = this._redirects, this.emit("response", t), this._requestBodyBuffers = [];
      return;
    }
    if (iTe(this._currentRequest), t.destroy(), ++this._redirectCount > this._options.maxRedirects) throw new B_n();
    var n,
      i = this._options.beforeRedirect;
    i && (n = Object.assign({
      Host: t.req.getHeader("host")
    }, this._options.headers));
    var s = this._options.method;
    ((e === 301 || e === 302) && this._options.method === "POST" || e === 303 && !/^(?:GET|HEAD)$/.test(this._options.method)) && (this._options.method = "GET", this._requestBodyBuffers = [], Y9e(/^content-/i, this._options.headers));
    var a = Y9e(/^host$/i, this._options.headers),
      o = nTe(this._currentUrl),
      c = a || o.host,
      u = /^\w+:/.test(r) ? this._currentUrl : VP.format(Object.assign(o, {
        host: c
      })),
      x = $_n(r, u);
    if (w9t("redirecting to", x.href), this._isRedirect = !0, J9e(x, this._options), (x.protocol !== o.protocol && x.protocol !== "https:" || x.host !== c && !F_n(x.host, c)) && Y9e(this._headerFilter, this._options.headers), l3(i)) {
      var l = {
          headers: t.headers,
          statusCode: e
        },
        d = {
          url: u,
          method: s,
          headers: n
        };
      i(this._options, l, d), this._sanitizeOptions(this._options);
    }
    this._performRequest();
  };
  function C9t(t) {
    var e = {
        maxRedirects: 21,
        maxBodyLength: 10485760
      },
      r = {};
    return Object.keys(t).forEach(function (n) {
      var i = n + ":",
        s = r[i] = t[n],
        a = e[n] = Object.create(s);
      function o(u, x, l) {
        return H_n(u) ? u = J9e(u) : x3(u) ? u = J9e(nTe(u)) : (l = x, x = R9t(u), u = {
          protocol: i
        }), l3(x) && (l = x, x = null), x = Object.assign({
          maxRedirects: e.maxRedirects,
          maxBodyLength: e.maxBodyLength
        }, u, x), x.nativeProtocols = r, !x3(x.host) && !x3(x.hostname) && (x.hostname = "::1"), Z9e.equal(x.protocol, i, "protocol mismatch"), w9t("options", x), new dx(x, l);
      }
      function c(u, x, l) {
        var d = a.request(u, x, l);
        return d.end(), d;
      }
      Object.defineProperties(a, {
        request: {
          value: o,
          configurable: !0,
          enumerable: !0,
          writable: !0
        },
        get: {
          value: c,
          configurable: !0,
          enumerable: !0,
          writable: !0
        }
      });
    }), e;
  }
  function T9t() {}
  function nTe(t) {
    var e;
    if (eTe) e = new HP(t);else if (e = R9t(VP.parse(t)), !x3(e.protocol)) throw new K9e({
      input: t
    });
    return e;
  }
  function $_n(t, e) {
    return eTe ? new HP(t, e) : nTe(VP.resolve(e, t));
  }
  function R9t(t) {
    if (/^\[/.test(t.hostname) && !/^\[[:0-9a-f]+\]$/i.test(t.hostname)) throw new K9e({
      input: t.href || t
    });
    if (/^\[/.test(t.host) && !/^\[[:0-9a-f]+\](:\d+)?$/i.test(t.host)) throw new K9e({
      input: t.href || t
    });
    return t;
  }
  function J9e(t, e) {
    var r = e || {};
    for (var n of k_n) r[n] = t[n];
    return r.hostname.startsWith("[") && (r.hostname = r.hostname.slice(1, -1)), r.port !== "" && (r.port = Number(r.port)), r.path = r.search ? r.pathname + r.search : r.pathname, r;
  }
  function Y9e(t, e) {
    var r;
    for (var n in e) t.test(n) && (r = e[n], delete e[n]);
    return r === null || typeof r > "u" ? void 0 : String(r).trim();
  }
  function GP(t, e, r) {
    function n(i) {
      l3(Error.captureStackTrace) && Error.captureStackTrace(this, this.constructor), Object.assign(this, i || {}), this.code = t, this.message = this.cause ? e + ": " + this.cause.message : e;
    }
    return n.prototype = new (r || Error)(), Object.defineProperties(n.prototype, {
      constructor: {
        value: n,
        enumerable: !1
      },
      name: {
        value: "Error [" + t + "]",
        enumerable: !1
      }
    }), n;
  }
  function iTe(t, e) {
    for (var r of tTe) t.removeListener(r, rTe[r]);
    t.on("error", T9t), t.destroy(e);
  }
  function F_n(t, e) {
    Z9e(x3(t) && x3(e));
    var r = t.length - e.length - 1;
    return r > 0 && t[r] === "." && t.endsWith(e);
  }
  function q_n(t) {
    return t instanceof Array;
  }
  function x3(t) {
    return typeof t == "string" || t instanceof String;
  }
  function l3(t) {
    return typeof t == "function";
  }
  function j_n(t) {
    return typeof t == "object" && "length" in t;
  }
  function H_n(t) {
    return HP && t instanceof HP;
  }
  function V_n(t) {
    return t.replace(/[\]\\/()*+?.$]/g, "\\$&");
  }
  sTe.exports = C9t({
    http: D_n,
    https: P_n
  });
  sTe.exports.wrap = C9t;
});
var BK = S(em => {
  "use strict";

  Object.defineProperty(em, "__esModule", {
    value: !0
  });
  em.AttributeAction = em.IgnoreCaseMode = em.SelectorType = void 0;
  var BIn;
  (function (t) {
    t.Attribute = "attribute", t.Pseudo = "pseudo", t.PseudoElement = "pseudo-element", t.Tag = "tag", t.Universal = "universal", t.Adjacent = "adjacent", t.Child = "child", t.Descendant = "descendant", t.Parent = "parent", t.Sibling = "sibling", t.ColumnCombinator = "column-combinator";
  })(BIn = em.SelectorType || (em.SelectorType = {}));
  em.IgnoreCaseMode = {
    Unknown: null,
    QuirksMode: "quirks",
    IgnoreCase: !0,
    CaseSensitive: !1
  };
  var MIn;
  (function (t) {
    t.Any = "any", t.Element = "element", t.End = "end", t.Equals = "equals", t.Exists = "exists", t.Hyphen = "hyphen", t.Not = "not", t.Start = "start";
  })(MIn = em.AttributeAction || (em.AttributeAction = {}));
});
var CNt = S($S => {
  "use strict";

  Object.defineProperty($S, "__esModule", {
    value: !0
  });
  $S.parse = $S.isTraversal = void 0;
  var pi = BK(),
    vNt = /^[^\\#]?(?:\\(?:[\da-f]{1,6}\s?|.)|[\w\-\u00b0-\uFFFF])+/,
    LIn = /\\([\da-f]{1,6}\s?|(\s)|.)/gi,
    UIn = new Map([[126, pi.AttributeAction.Element], [94, pi.AttributeAction.Start], [36, pi.AttributeAction.End], [42, pi.AttributeAction.Any], [33, pi.AttributeAction.Not], [124, pi.AttributeAction.Hyphen]]),
    $In = new Set(["has", "not", "matches", "is", "where", "host", "host-context"]);
  function SNt(t) {
    switch (t.type) {
      case pi.SelectorType.Adjacent:
      case pi.SelectorType.Child:
      case pi.SelectorType.Descendant:
      case pi.SelectorType.Parent:
      case pi.SelectorType.Sibling:
      case pi.SelectorType.ColumnCombinator:
        return !0;
      default:
        return !1;
    }
  }
  $S.isTraversal = SNt;
  var FIn = new Set(["contains", "icontains"]);
  function qIn(t, e, r) {
    var n = parseInt(e, 16) - 65536;
    return n !== n || r ? e : n < 0 ? String.fromCharCode(n + 65536) : String.fromCharCode(n >> 10 | 55296, n & 1023 | 56320);
  }
  function mO(t) {
    return t.replace(LIn, qIn);
  }
  function pRe(t) {
    return t === 39 || t === 34;
  }
  function INt(t) {
    return t === 32 || t === 9 || t === 10 || t === 12 || t === 13;
  }
  function jIn(t) {
    var e = [],
      r = wNt(e, "".concat(t), 0);
    if (r < t.length) throw new Error("Unmatched selector: ".concat(t.slice(r)));
    return e;
  }
  $S.parse = jIn;
  function wNt(t, e, r) {
    var n = [];
    function i(O) {
      var $ = e.slice(r + O).match(vNt);
      if (!$) throw new Error("Expected name, found ".concat(e.slice(r)));
      var q = $[0];
      return r += O + q.length, mO(q);
    }
    function s(O) {
      for (r += O; r < e.length && INt(e.charCodeAt(r));) r++;
    }
    function a() {
      r += 1;
      for (var O = r, $ = 1; $ > 0 && r < e.length; r++) e.charCodeAt(r) === 40 && !o(r) ? $++ : e.charCodeAt(r) === 41 && !o(r) && $--;
      if ($) throw new Error("Parenthesis not matched");
      return mO(e.slice(O, r - 1));
    }
    function o(O) {
      for (var $ = 0; e.charCodeAt(--O) === 92;) $++;
      return ($ & 1) === 1;
    }
    function c() {
      if (n.length > 0 && SNt(n[n.length - 1])) throw new Error("Did not expect successive traversals.");
    }
    function u(O) {
      if (n.length > 0 && n[n.length - 1].type === pi.SelectorType.Descendant) {
        n[n.length - 1].type = O;
        return;
      }
      c(), n.push({
        type: O
      });
    }
    function x(O, $) {
      n.push({
        type: pi.SelectorType.Attribute,
        name: O,
        action: $,
        value: i(1),
        namespace: null,
        ignoreCase: "quirks"
      });
    }
    function l() {
      if (n.length && n[n.length - 1].type === pi.SelectorType.Descendant && n.pop(), n.length === 0) throw new Error("Empty sub-selector");
      t.push(n);
    }
    if (s(0), e.length === r) return r;
    e: for (; r < e.length;) {
      var d = e.charCodeAt(r);
      switch (d) {
        case 32:
        case 9:
        case 10:
        case 12:
        case 13:
          {
            (n.length === 0 || n[0].type !== pi.SelectorType.Descendant) && (c(), n.push({
              type: pi.SelectorType.Descendant
            })), s(1);
            break;
          }
        case 62:
          {
            u(pi.SelectorType.Child), s(1);
            break;
          }
        case 60:
          {
            u(pi.SelectorType.Parent), s(1);
            break;
          }
        case 126:
          {
            u(pi.SelectorType.Sibling), s(1);
            break;
          }
        case 43:
          {
            u(pi.SelectorType.Adjacent), s(1);
            break;
          }
        case 46:
          {
            x("class", pi.AttributeAction.Element);
            break;
          }
        case 35:
          {
            x("id", pi.AttributeAction.Equals);
            break;
          }
        case 91:
          {
            s(1);
            var f = void 0,
              p = null;
            e.charCodeAt(r) === 124 ? f = i(1) : e.startsWith("*|", r) ? (p = "*", f = i(2)) : (f = i(0), e.charCodeAt(r) === 124 && e.charCodeAt(r + 1) !== 61 && (p = f, f = i(1))), s(0);
            var h = pi.AttributeAction.Exists,
              m = UIn.get(e.charCodeAt(r));
            if (m) {
              if (h = m, e.charCodeAt(r + 1) !== 61) throw new Error("Expected `=`");
              s(2);
            } else e.charCodeAt(r) === 61 && (h = pi.AttributeAction.Equals, s(1));
            var g = "",
              y = null;
            if (h !== "exists") {
              if (pRe(e.charCodeAt(r))) {
                for (var b = e.charCodeAt(r), A = r + 1; A < e.length && (e.charCodeAt(A) !== b || o(A));) A += 1;
                if (e.charCodeAt(A) !== b) throw new Error("Attribute value didn't end");
                g = mO(e.slice(r + 1, A)), r = A + 1;
              } else {
                for (var _ = r; r < e.length && (!INt(e.charCodeAt(r)) && e.charCodeAt(r) !== 93 || o(r));) r += 1;
                g = mO(e.slice(_, r));
              }
              s(0);
              var I = e.charCodeAt(r) | 32;
              I === 115 ? (y = !1, s(1)) : I === 105 && (y = !0, s(1));
            }
            if (e.charCodeAt(r) !== 93) throw new Error("Attribute selector didn't terminate");
            r += 1;
            var w = {
              type: pi.SelectorType.Attribute,
              name: f,
              action: h,
              value: g,
              namespace: p,
              ignoreCase: y
            };
            n.push(w);
            break;
          }
        case 58:
          {
            if (e.charCodeAt(r + 1) === 58) {
              n.push({
                type: pi.SelectorType.PseudoElement,
                name: i(2).toLowerCase(),
                data: e.charCodeAt(r) === 40 ? a() : null
              });
              continue;
            }
            var C = i(1).toLowerCase(),
              R = null;
            if (e.charCodeAt(r) === 40) if ($In.has(C)) {
              if (pRe(e.charCodeAt(r + 1))) throw new Error("Pseudo-selector ".concat(C, " cannot be quoted"));
              if (R = [], r = wNt(R, e, r + 1), e.charCodeAt(r) !== 41) throw new Error("Missing closing parenthesis in :".concat(C, " (").concat(e, ")"));
              r += 1;
            } else {
              if (R = a(), FIn.has(C)) {
                var D = R.charCodeAt(0);
                D === R.charCodeAt(R.length - 1) && pRe(D) && (R = R.slice(1, -1));
              }
              R = mO(R);
            }
            n.push({
              type: pi.SelectorType.Pseudo,
              name: C,
              data: R
            });
            break;
          }
        case 44:
          {
            l(), n = [], s(1);
            break;
          }
        default:
          {
            if (e.startsWith("/*", r)) {
              var P = e.indexOf("*/", r + 2);
              if (P < 0) throw new Error("Comment was not terminated");
              r = P + 2, n.length === 0 && s(0);
              break;
            }
            var p = null,
              k = void 0;
            if (d === 42) r += 1, k = "*";else if (d === 124) {
              if (k = "", e.charCodeAt(r + 1) === 124) {
                u(pi.SelectorType.ColumnCombinator), s(2);
                break;
              }
            } else if (vNt.test(e.slice(r))) k = i(0);else break e;
            e.charCodeAt(r) === 124 && e.charCodeAt(r + 1) !== 124 && (p = k, e.charCodeAt(r + 1) === 42 ? (k = "*", r += 2) : k = i(1)), n.push(k === "*" ? {
              type: pi.SelectorType.Universal,
              namespace: p
            } : {
              type: pi.SelectorType.Tag,
              name: k,
              namespace: p
            });
          }
      }
    }
    return l(), r;
  }
});
var kNt = S(qS => {
  "use strict";

  var MK = qS && qS.__spreadArray || function (t, e, r) {
    if (r || arguments.length === 2) for (var n = 0, i = e.length, s; n < i; n++) (s || !(n in e)) && (s || (s = Array.prototype.slice.call(e, 0, n)), s[n] = e[n]);
    return t.concat(s || Array.prototype.slice.call(e));
  };
  Object.defineProperty(qS, "__esModule", {
    value: !0
  });
  qS.stringify = void 0;
  var ma = BK(),
    NNt = ["\\", "\""],
    DNt = MK(MK([], NNt, !0), ["(", ")"], !1),
    HIn = new Set(NNt.map(function (t) {
      return t.charCodeAt(0);
    })),
    TNt = new Set(DNt.map(function (t) {
      return t.charCodeAt(0);
    })),
    FS = new Set(MK(MK([], DNt, !0), ["~", "^", "$", "*", "+", "!", "|", ":", "[", "]", " ", "."], !1).map(function (t) {
      return t.charCodeAt(0);
    }));
  function PNt(t) {
    return t.map(function (e) {
      return e.map(VIn).join("");
    }).join(", ");
  }
  qS.stringify = PNt;
  function VIn(t, e, r) {
    switch (t.type) {
      case ma.SelectorType.Child:
        return e === 0 ? "> " : " > ";
      case ma.SelectorType.Parent:
        return e === 0 ? "< " : " < ";
      case ma.SelectorType.Sibling:
        return e === 0 ? "~ " : " ~ ";
      case ma.SelectorType.Adjacent:
        return e === 0 ? "+ " : " + ";
      case ma.SelectorType.Descendant:
        return " ";
      case ma.SelectorType.ColumnCombinator:
        return e === 0 ? "|| " : " || ";
      case ma.SelectorType.Universal:
        return t.namespace === "*" && e + 1 < r.length && "name" in r[e + 1] ? "" : "".concat(ONt(t.namespace), "*");
      case ma.SelectorType.Tag:
        return RNt(t);
      case ma.SelectorType.PseudoElement:
        return "::".concat(Bg(t.name, FS)).concat(t.data === null ? "" : "(".concat(Bg(t.data, TNt), ")"));
      case ma.SelectorType.Pseudo:
        return ":".concat(Bg(t.name, FS)).concat(t.data === null ? "" : "(".concat(typeof t.data == "string" ? Bg(t.data, TNt) : PNt(t.data), ")"));
      case ma.SelectorType.Attribute:
        {
          if (t.name === "id" && t.action === ma.AttributeAction.Equals && t.ignoreCase === "quirks" && !t.namespace) return "#".concat(Bg(t.value, FS));
          if (t.name === "class" && t.action === ma.AttributeAction.Element && t.ignoreCase === "quirks" && !t.namespace) return ".".concat(Bg(t.value, FS));
          var n = RNt(t);
          return t.action === ma.AttributeAction.Exists ? "[".concat(n, "]") : "[".concat(n).concat(GIn(t.action), "=\"").concat(Bg(t.value, HIn), "\"").concat(t.ignoreCase === null ? "" : t.ignoreCase ? " i" : " s", "]");
        }
    }
  }
  function GIn(t) {
    switch (t) {
      case ma.AttributeAction.Equals:
        return "";
      case ma.AttributeAction.Element:
        return "~";
      case ma.AttributeAction.Start:
        return "^";
      case ma.AttributeAction.End:
        return "$";
      case ma.AttributeAction.Any:
        return "*";
      case ma.AttributeAction.Not:
        return "!";
      case ma.AttributeAction.Hyphen:
        return "|";
      case ma.AttributeAction.Exists:
        throw new Error("Shouldn't be here");
    }
  }
  function RNt(t) {
    return "".concat(ONt(t.namespace)).concat(Bg(t.name, FS));
  }
  function ONt(t) {
    return t !== null ? "".concat(t === "*" ? "*" : Bg(t, FS), "|") : "";
  }
  function Bg(t, e) {
    for (var r = 0, n = "", i = 0; i < t.length; i++) e.has(t.charCodeAt(i)) && (n += "".concat(t.slice(r, i), "\\").concat(t.charAt(i)), r = i + 1);
    return n.length > 0 ? n + t.slice(r) : t;
  }
});
var jS = S(gl => {
  "use strict";

  var QIn = gl && gl.__createBinding || (Object.create ? function (t, e, r, n) {
      n === void 0 && (n = r);
      var i = Object.getOwnPropertyDescriptor(e, r);
      (!i || ("get" in i ? !e.__esModule : i.writable || i.configurable)) && (i = {
        enumerable: !0,
        get: function () {
          return e[r];
        }
      }), Object.defineProperty(t, n, i);
    } : function (t, e, r, n) {
      n === void 0 && (n = r), t[n] = e[r];
    }),
    zIn = gl && gl.__exportStar || function (t, e) {
      for (var r in t) r !== "default" && !Object.prototype.hasOwnProperty.call(e, r) && QIn(e, t, r);
    };
  Object.defineProperty(gl, "__esModule", {
    value: !0
  });
  gl.stringify = gl.parse = gl.isTraversal = void 0;
  zIn(BK(), gl);
  var BNt = CNt();
  Object.defineProperty(gl, "isTraversal", {
    enumerable: !0,
    get: function () {
      return BNt.isTraversal;
    }
  });
  Object.defineProperty(gl, "parse", {
    enumerable: !0,
    get: function () {
      return BNt.parse;
    }
  });
  var YIn = kNt();
  Object.defineProperty(gl, "stringify", {
    enumerable: !0,
    get: function () {
      return YIn.stringify;
    }
  });
});
var c7 = S((Vns, MNt) => {
  MNt.exports = {
    trueFunc: function () {
      return !0;
    },
    falseFunc: function () {
      return !1;
    }
  };
});
function IP(t, e) {
  return function () {
    return t.apply(e, arguments);
  };
}
var {
  toString: Bbn
} = Object.prototype;
var {
  getPrototypeOf: cS
} = Object;
var {
  iterator: wP,
  toStringTag: Owt
} = Symbol;
var PY = (({
  hasOwnProperty: t
}) => (e, r) => t.call(e, r))(Object.prototype);
var SP = (t, e) => {
  let r = t,
    n = [];
  for (; r != null && r !== Object.prototype;) {
    if (n.indexOf(r) !== -1) return !1;
    if (n.push(r), PY(r, e)) return !0;
    r = cS(r);
  }
  return !1;
};
var Mbn = (t, e) => t != null && SP(t, e) ? t[e] : void 0;
var Z8e = (t => e => {
  let r = Bbn.call(e);
  return t[r] || (t[r] = r.slice(8, -1).toLowerCase());
})(Object.create(null));
var Ld = t => (t = t.toLowerCase(), e => Z8e(e) === t);
var OY = t => e => typeof e === t;
var {
  isArray: n3
} = Array;
var i3 = OY("undefined");
function uS(t) {
  return t !== null && !i3(t) && t.constructor !== null && !i3(t.constructor) && ux(t.constructor.isBuffer) && t.constructor.isBuffer(t);
}
var kwt = Ld("ArrayBuffer");
function Lbn(t) {
  let e;
  return typeof ArrayBuffer < "u" && ArrayBuffer.isView ? e = ArrayBuffer.isView(t) : e = t && t.buffer && kwt(t.buffer), e;
}
var Ubn = OY("string");
var ux = OY("function");
var Bwt = OY("number");
var xS = t => t !== null && typeof t == "object";
var $bn = t => t === !0 || t === !1;
var DY = t => {
  if (!xS(t)) return !1;
  let e = cS(t);
  return (e === null || e === Object.prototype || cS(e) === null) && !SP(t, Owt) && !SP(t, wP);
};
var Fbn = t => {
  if (!xS(t) || uS(t)) return !1;
  try {
    return Object.keys(t).length === 0 && Object.getPrototypeOf(t) === Object.prototype;
  } catch {
    return !1;
  }
};
var qbn = Ld("Date");
var jbn = Ld("File");
var Hbn = t => !!(t && typeof t.uri < "u");
var Vbn = t => t && typeof t.getParts < "u";
var Gbn = Ld("Blob");
var Qbn = Ld("FileList");
var zbn = Ld("Set");
var Ybn = t => xS(t) && ux(t.pipe);
function Kbn() {
  return typeof globalThis < "u" ? globalThis : typeof self < "u" ? self : typeof window < "u" ? window : typeof global < "u" ? global : {};
}
var Dwt = Kbn();
var Pwt = typeof Dwt.FormData < "u" ? Dwt.FormData : void 0;
var Wbn = t => {
  if (!t) return !1;
  if (Pwt && t instanceof Pwt) return !0;
  let e = cS(t);
  if (!e || e === Object.prototype || !ux(t.append)) return !1;
  let r = Z8e(t);
  return r === "formdata" || r === "object" && ux(t.toString) && t.toString() === "[object FormData]";
};
var Jbn = Ld("URLSearchParams");
var [Xbn, Zbn, eAn, tAn] = ["ReadableStream", "Request", "Response", "Headers"].map(Ld);
var rAn = t => t.trim ? t.trim() : t.replace(/^[\s\uFEFF\xA0]+|[\s\uFEFF\xA0]+$/g, "");
function CP(t, e, {
  allOwnKeys: r = !1
} = {}) {
  if (t === null || typeof t > "u") return;
  let n, i;
  if (typeof t != "object" && (t = [t]), n3(t)) for (n = 0, i = t.length; n < i; n++) e.call(null, t[n], n, t);else {
    if (uS(t)) return;
    let s = r ? Object.getOwnPropertyNames(t) : Object.keys(t),
      a = s.length,
      o;
    for (n = 0; n < a; n++) o = s[n], e.call(null, t[o], o, t);
  }
}
function Mwt(t, e) {
  if (uS(t)) return null;
  e = e.toLowerCase();
  let r = Object.keys(t),
    n = r.length,
    i;
  for (; n-- > 0;) if (i = r[n], e === i.toLowerCase()) return i;
  return null;
}
var r3 = typeof globalThis < "u" ? globalThis : typeof self < "u" ? self : typeof window < "u" ? window : global;
var Lwt = t => !i3(t) && t !== r3;
function X8e(...t) {
  let {
      caseless: e,
      skipUndefined: r
    } = Lwt(this) && this || {},
    n = {},
    i = (s, a) => {
      if (a === "__proto__" || a === "constructor" || a === "prototype") return;
      let o = e && typeof a == "string" && Mwt(n, a) || a,
        c = PY(n, o) ? n[o] : void 0;
      DY(c) && DY(s) ? n[o] = X8e(c, s) : DY(s) ? n[o] = X8e({}, s) : n3(s) ? n[o] = s.slice() : (!r || !i3(s)) && (n[o] = s);
    };
  for (let s = 0, a = t.length; s < a; s++) {
    let o = t[s];
    if (!o || uS(o) || (CP(o, i), typeof o != "object" || n3(o))) continue;
    let c = Object.getOwnPropertySymbols(o);
    for (let u = 0; u < c.length; u++) {
      let x = c[u];
      pAn.call(o, x) && i(o[x], x);
    }
  }
  return n;
}
var nAn = (t, e, r, {
  allOwnKeys: n
} = {}) => (CP(e, (i, s) => {
  r && ux(i) ? Object.defineProperty(t, s, {
    __proto__: null,
    value: IP(i, r),
    writable: !0,
    enumerable: !0,
    configurable: !0
  }) : Object.defineProperty(t, s, {
    __proto__: null,
    value: i,
    writable: !0,
    enumerable: !0,
    configurable: !0
  });
}, {
  allOwnKeys: n
}), t);
var iAn = t => (t.charCodeAt(0) === 65279 && (t = t.slice(1)), t);
var sAn = (t, e, r, n) => {
  t.prototype = Object.create(e.prototype, n), Object.defineProperty(t.prototype, "constructor", {
    __proto__: null,
    value: t,
    writable: !0,
    enumerable: !1,
    configurable: !0
  }), Object.defineProperty(t, "super", {
    __proto__: null,
    value: e.prototype
  }), r && Object.assign(t.prototype, r);
};
var aAn = (t, e, r, n) => {
  let i,
    s,
    a,
    o = {};
  if (e = e || {}, t == null) return e;
  do {
    for (i = Object.getOwnPropertyNames(t), s = i.length; s-- > 0;) a = i[s], (!n || n(a, t, e)) && !o[a] && (e[a] = t[a], o[a] = !0);
    t = r !== !1 && cS(t);
  } while (t && (!r || r(t, e)) && t !== Object.prototype);
  return e;
};
var oAn = (t, e, r) => {
  t = String(t), (r === void 0 || r > t.length) && (r = t.length), r -= e.length;
  let n = t.indexOf(e, r);
  return n !== -1 && n === r;
};
var cAn = t => {
  if (!t) return null;
  if (n3(t)) return t;
  let e = t.length;
  if (!Bwt(e)) return null;
  let r = new Array(e);
  for (; e-- > 0;) r[e] = t[e];
  return r;
};
var uAn = (t => e => t && e instanceof t)(typeof Uint8Array < "u" && cS(Uint8Array));
var xAn = (t, e) => {
  let n = (t && t[wP]).call(t),
    i;
  for (; (i = n.next()) && !i.done;) {
    let s = i.value;
    e.call(t, s[0], s[1]);
  }
};
var lAn = (t, e) => {
  let r,
    n = [];
  for (; (r = t.exec(e)) !== null;) n.push(r);
  return n;
};
var dAn = Ld("HTMLFormElement");
var fAn = t => t.toLowerCase().replace(/[-_\s]([a-z\d])(\w*)/g, function (r, n, i) {
  return n.toUpperCase() + i;
});
var {
  propertyIsEnumerable: pAn
} = Object.prototype;
var hAn = Ld("RegExp");
var Uwt = (t, e) => {
  let r = Object.getOwnPropertyDescriptors(t),
    n = {};
  CP(r, (i, s) => {
    let a;
    (a = e(i, s, t)) !== !1 && (n[s] = a || i);
  }), Object.defineProperties(t, n);
};
var mAn = t => {
  Uwt(t, (e, r) => {
    if (ux(t) && ["arguments", "caller", "callee"].includes(r)) return !1;
    let n = t[r];
    if (ux(n)) {
      if (e.enumerable = !1, "writable" in e) {
        e.writable = !1;
        return;
      }
      e.set || (e.set = () => {
        throw Error("Can not rewrite read-only method '" + r + "'");
      });
    }
  });
};
var gAn = (t, e) => {
  let r = {},
    n = i => {
      i.forEach(s => {
        r[s] = !0;
      });
    };
  return n3(t) ? n(t) : n(String(t).split(e)), r;
};
var yAn = () => {};
var bAn = (t, e) => t != null && Number.isFinite(t = +t) ? t : e;
function AAn(t) {
  return !!(t && ux(t.append) && t[Owt] === "FormData" && t[wP]);
}
var _An = t => {
  let e = new WeakSet(),
    r = n => {
      if (xS(n)) {
        if (e.has(n)) return;
        if (uS(n)) return n;
        if (!("toJSON" in n)) {
          e.add(n);
          let i;
          if (zbn(n)) {
            i = [];
            for (let s of n) {
              let a = r(s);
              !i3(a) && i.push(a);
            }
          } else i = n3(n) ? [] : {}, CP(n, (s, a) => {
            let o = r(s);
            !i3(o) && (i[a] = o);
          });
          return e.delete(n), i;
        }
      }
      return n;
    };
  return r(t);
};
var EAn = Ld("AsyncFunction");
var vAn = t => t && (xS(t) || ux(t)) && ux(t.then) && ux(t.catch);
var $wt = ((t, e) => t ? setImmediate : e ? ((r, n) => (r3.addEventListener("message", ({
  source: i,
  data: s
}) => {
  i === r3 && s === r && n.length && n.shift()();
}, !1), i => {
  n.push(i), r3.postMessage(r, "*");
}))(`axios@${Math.random()}`, []) : r => setTimeout(r))(typeof setImmediate == "function", ux(r3.postMessage));
var IAn = typeof queueMicrotask < "u" ? queueMicrotask.bind(r3) : typeof process < "u" && process.nextTick || $wt;
var Fwt = t => t != null && ux(t[wP]);
var SAn = t => t != null && SP(t, wP) && Fwt(t);
var pe = {
  isArray: n3,
  isArrayBuffer: kwt,
  isBuffer: uS,
  isFormData: Wbn,
  isArrayBufferView: Lbn,
  isString: Ubn,
  isNumber: Bwt,
  isBoolean: $bn,
  isObject: xS,
  isPlainObject: DY,
  isEmptyObject: Fbn,
  isReadableStream: Xbn,
  isRequest: Zbn,
  isResponse: eAn,
  isHeaders: tAn,
  isUndefined: i3,
  isDate: qbn,
  isFile: jbn,
  isReactNativeBlob: Hbn,
  isReactNative: Vbn,
  isBlob: Gbn,
  isRegExp: hAn,
  isFunction: ux,
  isStream: Ybn,
  isURLSearchParams: Jbn,
  isTypedArray: uAn,
  isFileList: Qbn,
  forEach: CP,
  merge: X8e,
  extend: nAn,
  trim: rAn,
  stripBOM: iAn,
  inherits: sAn,
  toFlatObject: aAn,
  kindOf: Z8e,
  kindOfTest: Ld,
  endsWith: oAn,
  toArray: cAn,
  forEachEntry: xAn,
  matchAll: lAn,
  isHTMLForm: dAn,
  hasOwnProperty: PY,
  hasOwnProp: PY,
  hasOwnInPrototypeChain: SP,
  getSafeProp: Mbn,
  reduceDescriptors: Uwt,
  freezeMethods: mAn,
  toObjectSet: gAn,
  toCamelCase: fAn,
  noop: yAn,
  toFiniteNumber: bAn,
  findKey: Mwt,
  global: r3,
  isContextDefined: Lwt,
  isSpecCompliantForm: AAn,
  toJSONObject: _An,
  isAsyncFn: EAn,
  isThenable: vAn,
  setImmediate: $wt,
  asap: IAn,
  isIterable: Fwt,
  isSafeIterable: SAn
};
var wAn = pe.toObjectSet(["age", "authorization", "content-length", "content-type", "etag", "expires", "from", "host", "if-modified-since", "if-unmodified-since", "last-modified", "location", "max-forwards", "proxy-authorization", "referer", "retry-after", "user-agent"]);
var qwt = t => {
  let e = {},
    r,
    n,
    i;
  return t && t.split(`
`).forEach(function (a) {
    i = a.indexOf(":"), r = a.substring(0, i).trim().toLowerCase(), n = a.substring(i + 1).trim();
    let o = pe.hasOwnProp(e, r);
    !r || o && pe.hasOwnProp(wAn, r) || (r === "set-cookie" ? o ? e[r].push(n) : e[r] = [n] : e[r] = o ? e[r] + ", " + n : n);
  }), e;
};
function CAn(t) {
  let e = 0,
    r = t.length;
  for (; e < r;) {
    let n = t.charCodeAt(e);
    if (n !== 9 && n !== 32) break;
    e += 1;
  }
  for (; r > e;) {
    let n = t.charCodeAt(r - 1);
    if (n !== 9 && n !== 32) break;
    r -= 1;
  }
  return e === 0 && r === t.length ? t : t.slice(e, r);
}
var TAn = new RegExp("[\\u0000-\\u0008\\u000a-\\u001f\\u007f]+", "g");
var RAn = new RegExp("[^\\u0009\\u0020-\\u007e\\u0080-\\u00ff]+", "g");
function e9e(t, e) {
  return pe.isArray(t) ? t.map(r => e9e(r, e)) : CAn(String(t).replace(e, ""));
}
var jwt = t => e9e(t, TAn);
var NAn = t => e9e(t, RAn);
function lS(t) {
  let e = Object.create(null);
  return pe.forEach(t.toJSON(), (r, n) => {
    e[n] = NAn(r);
  }), e;
}
var Hwt = Symbol("internals");
function TP(t) {
  return t && String(t).trim().toLowerCase();
}
function kY(t) {
  return t === !1 || t == null ? t : pe.isArray(t) ? t.map(kY) : jwt(String(t));
}
function DAn(t) {
  let e = Object.create(null),
    r = /([^\s,;=]+)\s*(?:=\s*([^,;]+))?/g,
    n;
  for (; n = r.exec(t);) e[n[1]] = n[2];
  return e;
}
var PAn = /^[!#$%&'*+\-.^_`|~0-9A-Za-z]+$/;
function t9e(t) {
  let e = 0,
    r = t.length;
  for (; e < r;) {
    let n = t.charCodeAt(e);
    if (n !== 9 && n !== 32) break;
    e += 1;
  }
  for (; r > e;) {
    let n = t.charCodeAt(r - 1);
    if (n !== 9 && n !== 32) break;
    r -= 1;
  }
  return e === 0 && r === t.length ? t : t.slice(e, r);
}
function OAn(t) {
  let e = t.length - 1;
  if (e < 1 || t.charCodeAt(0) !== 34 || t.charCodeAt(e) !== 34) return t;
  let r = "";
  for (let n = 1; n < e; n++) {
    let i = t.charCodeAt(n);
    if (i === 34 || i === 92 && (n += 1, n >= e)) return t;
    r += t[n];
  }
  return r;
}
function kAn(t) {
  let e = Object.create(null),
    r = String(t),
    n = 0,
    i = !1,
    s = !1;
  function a(o) {
    let c = t9e(r.slice(n, o)),
      u = c.indexOf("=");
    if (u < 1) return;
    let x = t9e(c.slice(0, u));
    if (!PAn.test(x)) return;
    let l = x.toLowerCase();
    if (l === "__proto__" || l === "constructor" || l === "prototype") return;
    let d = t9e(c.slice(u + 1));
    e[l] = OAn(d);
  }
  for (let o = 0; o < r.length; o++) {
    let c = r.charCodeAt(o);
    i ? s ? s = !1 : c === 92 ? s = !0 : c === 34 && (i = !1) : c === 34 ? i = !0 : (c === 44 || c === 59) && (a(o), n = o + 1);
  }
  return a(r.length), e;
}
var BAn = t => /^[-_a-zA-Z0-9^`|~,!#$%&'*+.]+$/.test(t.trim());
function r9e(t, e, r, n, i) {
  if (pe.isFunction(n)) return n.call(this, e, r);
  if (i && (e = r), !!pe.isString(e)) {
    if (pe.isString(n)) return e.indexOf(n) !== -1;
    if (pe.isRegExp(n)) return n.test(e);
  }
}
function MAn(t) {
  return t.trim().toLowerCase().replace(/([a-z\d])(\w*)/g, (e, r, n) => r.toUpperCase() + n);
}
function LAn(t, e) {
  let r = pe.toCamelCase(" " + e);
  ["get", "set", "has"].forEach(n => {
    Object.defineProperty(t, n + r, {
      __proto__: null,
      value: function (i, s, a) {
        return this[n].call(this, e, i, s, a);
      },
      configurable: !0
    });
  });
}
var dS = class {
  constructor(e) {
    e && this.set(e);
  }
  set(e, r, n) {
    let i = this;
    function s(o, c, u) {
      let x = TP(c);
      if (!x) return;
      let l = pe.findKey(i, x);
      (!l || i[l] === void 0 || u === !0 || u === void 0 && i[l] !== !1) && (i[l || c] = kY(o));
    }
    let a = (o, c) => pe.forEach(o, (u, x) => s(u, x, c));
    if (pe.isPlainObject(e) || e instanceof this.constructor) a(e, r);else if (pe.isString(e) && (e = e.trim()) && !BAn(e)) a(qwt(e), r);else if (pe.isObject(e) && pe.isSafeIterable(e)) {
      let o = Object.create(null),
        c,
        u;
      for (let x of e) {
        if (!pe.isArray(x)) throw new TypeError("Object iterator must return a key-value pair");
        u = x[0], pe.hasOwnProp(o, u) ? (c = o[u], o[u] = pe.isArray(c) ? [...c, x[1]] : [c, x[1]]) : o[u] = x[1];
      }
      a(o, r);
    } else e != null && s(r, e, n);
    return this;
  }
  get(e, r) {
    if (e = TP(e), e) {
      let n = pe.findKey(this, e);
      if (n) {
        let i = this[n];
        if (!r) return i;
        if (r === !0) return DAn(i);
        if (pe.isFunction(r)) return r.call(this, i, n);
        if (pe.isRegExp(r)) return r.exec(i);
        throw new TypeError("parser must be boolean|regexp|function");
      }
    }
  }
  has(e, r) {
    if (e = TP(e), e) {
      let n = pe.findKey(this, e);
      return !!(n && this[n] !== void 0 && (!r || r9e(this, this[n], n, r)));
    }
    return !1;
  }
  delete(e, r) {
    let n = this,
      i = !1;
    function s(a) {
      if (a = TP(a), a) {
        let o = pe.findKey(n, a);
        o && (!r || r9e(n, n[o], o, r)) && (delete n[o], i = !0);
      }
    }
    return pe.isArray(e) ? e.forEach(s) : s(e), i;
  }
  clear(e) {
    let r = Object.keys(this),
      n = r.length,
      i = !1;
    for (; n--;) {
      let s = r[n];
      (!e || r9e(this, this[s], s, e, !0)) && (delete this[s], i = !0);
    }
    return i;
  }
  normalize(e) {
    let r = this,
      n = {};
    return pe.forEach(this, (i, s) => {
      let a = pe.findKey(n, s);
      if (a) {
        r[a] = kY(i), delete r[s];
        return;
      }
      let o = e ? MAn(s) : String(s).trim();
      o !== s && delete r[s], r[o] = kY(i), n[o] = !0;
    }), this;
  }
  concat(...e) {
    return this.constructor.concat(this, ...e);
  }
  toJSON(e) {
    let r = Object.create(null);
    return pe.forEach(this, (n, i) => {
      n != null && n !== !1 && (r[i] = e && pe.isArray(n) ? n.join(", ") : n);
    }), r;
  }
  [Symbol.iterator]() {
    return Object.entries(this.toJSON())[Symbol.iterator]();
  }
  toString() {
    return Object.entries(this.toJSON()).map(([e, r]) => e + ": " + r).join(`
`);
  }
  getSetCookie() {
    let e = this.get("set-cookie");
    return pe.isArray(e) ? e : e == null || e === !1 ? [] : [e];
  }
  get [Symbol.toStringTag]() {
    return "AxiosHeaders";
  }
  static from(e) {
    return e instanceof this ? e : new this(e);
  }
  static parseParameters(e) {
    return kAn(e);
  }
  static concat(e, ...r) {
    let n = new this(e);
    return r.forEach(i => n.set(i)), n;
  }
  static accessor(e) {
    let n = (this[Hwt] = this[Hwt] = {
        accessors: {}
      }).accessors,
      i = this.prototype;
    function s(a) {
      let o = TP(a);
      n[o] || (LAn(i, a), n[o] = !0);
    }
    return pe.isArray(e) ? e.forEach(s) : s(e), this;
  }
};
dS.accessor(["Content-Type", "Content-Length", "Accept", "Accept-Encoding", "User-Agent", "Authorization"]);
pe.reduceDescriptors(dS.prototype, ({
  value: t
}, e) => {
  let r = e[0].toUpperCase() + e.slice(1);
  return {
    get: () => t,
    set(n) {
      this[r] = n;
    }
  };
});
pe.freezeMethods(dS);
var ms = dS;
var RP = "[REDACTED ****]";
function UAn(t) {
  if (pe.hasOwnProp(t, "toJSON")) return !0;
  let e = Object.getPrototypeOf(t);
  for (; e && e !== Object.prototype;) {
    if (pe.hasOwnProp(e, "toJSON")) return !0;
    e = Object.getPrototypeOf(e);
  }
  return !1;
}
function $An(t, e) {
  let r = new Set(e.map(s => String(s).toLowerCase())),
    n = [],
    i = s => {
      if (s === null || typeof s != "object" || pe.isBuffer(s)) return s;
      if (n.indexOf(s) !== -1) return;
      s instanceof ms && (s = s.toJSON()), n.push(s);
      let a;
      if (pe.isArray(s)) a = [], s.forEach((o, c) => {
        let u = i(o);
        pe.isUndefined(u) || (a[c] = u);
      });else {
        if (!pe.isPlainObject(s) && UAn(s)) return n.pop(), s;
        a = Object.create(null);
        for (let [o, c] of Object.entries(s)) {
          let u = r.has(o.toLowerCase()) ? RP : i(c);
          pe.isUndefined(u) || (a[o] = u);
        }
      }
      return n.pop(), a;
    };
  return i(t);
}
function Vwt(t) {
  try {
    return String(t);
  } catch {
    return "";
  }
}
function FAn(t) {
  return t.errors.map(r => {
    try {
      return r && r.message ? Vwt(r.message) : Vwt(r);
    } catch {
      return "";
    }
  }).filter(Boolean).join("; ") || t.name || "AggregateError";
}
var R0 = class t extends Error {
  static from(e, r, n, i, s, a) {
    let o = e.message;
    !o && pe.isArray(e.errors) && e.errors.length && (o = FAn(e));
    let c = new t(o, r || e.code, n, i, s);
    return Object.defineProperty(c, "cause", {
      __proto__: null,
      value: e,
      writable: !0,
      enumerable: !1,
      configurable: !0
    }), c.name = e.name, e.status != null && c.status == null && (c.status = e.status), a && Object.assign(c, a), c;
  }
  constructor(e, r, n, i, s) {
    super(e), Object.defineProperty(this, "message", {
      __proto__: null,
      value: e,
      enumerable: !0,
      writable: !0,
      configurable: !0
    }), this.name = "AxiosError", this.isAxiosError = !0, r && (this.code = r), n && (this.config = n), i && (this.request = i), s && (this.response = s, this.status = s.status);
  }
  toJSON() {
    let e = this.config,
      r = e && pe.hasOwnProp(e, "redact") ? e.redact : void 0,
      n = pe.isArray(r) && r.length > 0 ? $An(e, r) : pe.toJSONObject(e);
    return {
      message: this.message,
      name: this.name,
      description: this.description,
      number: this.number,
      fileName: this.fileName,
      lineNumber: this.lineNumber,
      columnNumber: this.columnNumber,
      stack: this.stack,
      config: n,
      code: this.code,
      status: this.status
    };
  }
};
R0.ERR_BAD_OPTION_VALUE = "ERR_BAD_OPTION_VALUE";
R0.ERR_BAD_OPTION = "ERR_BAD_OPTION";
R0.ECONNABORTED = "ECONNABORTED";
R0.ETIMEDOUT = "ETIMEDOUT";
R0.ECONNREFUSED = "ECONNREFUSED";
R0.ERR_NETWORK = "ERR_NETWORK";
R0.ERR_FR_TOO_MANY_REDIRECTS = "ERR_FR_TOO_MANY_REDIRECTS";
R0.ERR_DEPRECATED = "ERR_DEPRECATED";
R0.ERR_BAD_RESPONSE = "ERR_BAD_RESPONSE";
R0.ERR_BAD_REQUEST = "ERR_BAD_REQUEST";
R0.ERR_CANCELED = "ERR_CANCELED";
R0.ERR_NOT_SUPPORT = "ERR_NOT_SUPPORT";
R0.ERR_INVALID_URL = "ERR_INVALID_URL";
R0.ERR_FORM_DATA_DEPTH_EXCEEDED = "ERR_FORM_DATA_DEPTH_EXCEEDED";
var Xe = R0;
var Q8t = He(G8t(), 1);
var VY = Q8t.default;
var GY = {
  isBufferAvailable() {
    return typeof Buffer < "u";
  },
  from(t) {
    return Buffer.from(t);
  }
};
var w9e = 100;
function S9e(t) {
  return pe.isPlainObject(t) || pe.isArray(t);
}
function z8t(t) {
  return pe.endsWith(t, "[]") ? t.slice(0, -2) : t;
}
function I9e(t, e, r) {
  return t ? t.concat(e).map(function (i, s) {
    return i = z8t(i), !r && s ? "[" + i + "]" : i;
  }).join(r ? "." : "") : e;
}
function S3n(t) {
  return pe.isArray(t) && !t.some(S9e);
}
var w3n = pe.toFlatObject(pe, {}, null, function (e) {
  return /^is[A-Z]/.test(e);
});
function C3n(t, e, r) {
  if (!pe.isObject(t)) throw new TypeError("target must be an object");
  e = e || new (VY || FormData)(), r = pe.toFlatObject(r, {
    metaTokens: !0,
    dots: !1,
    indexes: !1
  }, !1, function (y, b) {
    return !pe.isUndefined(b[y]);
  });
  let n = r.metaTokens,
    i = r.visitor || p,
    s = r.dots,
    a = r.indexes,
    o = r.Blob || typeof Blob < "u" && Blob,
    c = r.maxDepth === void 0 ? w9e : r.maxDepth,
    u = o && pe.isSpecCompliantForm(e),
    x = [];
  if (!pe.isFunction(i)) throw new TypeError("visitor must be a function");
  function l(g) {
    if (g === null) return "";
    if (pe.isDate(g)) return g.toISOString();
    if (pe.isBoolean(g)) return g.toString();
    if (!u && pe.isBlob(g)) throw new Xe("Blob is not supported. Use a Buffer instead.");
    if (pe.isArrayBuffer(g) || pe.isTypedArray(g)) {
      if (u && typeof o == "function") return new o([g]);
      if (GY && GY.isBufferAvailable()) return GY.from(g);
      throw new Xe("Blob is not supported. Use a Buffer instead.", Xe.ERR_NOT_SUPPORT);
    }
    return g;
  }
  function d(g) {
    if (g > c) throw new Xe("Object is too deeply nested (" + g + " levels). Max depth: " + c, Xe.ERR_FORM_DATA_DEPTH_EXCEEDED);
  }
  function f(g, y) {
    if (c === 1 / 0) return JSON.stringify(g);
    let b = [];
    return JSON.stringify(g, function (_, I) {
      if (!pe.isObject(I)) return I;
      for (; b.length && b[b.length - 1] !== this;) b.pop();
      return b.push(I), d(y + b.length - 1), I;
    });
  }
  function p(g, y, b) {
    let A = g;
    if (pe.isReactNative(e) && pe.isReactNativeBlob(g)) return e.append(I9e(b, y, s), l(g)), !1;
    if (g && !b && typeof g == "object") {
      if (pe.endsWith(y, "{}")) y = n ? y : y.slice(0, -2), g = f(g, 1);else if (pe.isArray(g) && S3n(g) || (pe.isFileList(g) || pe.endsWith(y, "[]")) && (A = pe.toArray(g))) return y = z8t(y), A.forEach(function (I, w) {
        !(pe.isUndefined(I) || I === null) && e.append(a === !0 ? I9e([y], w, s) : a === null ? y : y + "[]", l(I));
      }), !1;
    }
    return S9e(g) ? !0 : (e.append(I9e(b, y, s), l(g)), !1);
  }
  let h = Object.assign(w3n, {
    defaultVisitor: p,
    convertValue: l,
    isVisitable: S9e
  });
  function m(g, y, b = 0) {
    if (!pe.isUndefined(g)) {
      if (d(b), x.indexOf(g) !== -1) throw new Error("Circular reference detected in " + y.join("."));
      x.push(g), pe.forEach(g, function (_, I) {
        (!(pe.isUndefined(_) || _ === null) && i.call(e, _, pe.isString(I) ? I.trim() : I, y, h)) === !0 && m(_, y ? y.concat(I) : [I], b + 1);
      }), x.pop();
    }
  }
  if (!pe.isObject(t)) throw new TypeError("data must be an object");
  return m(t), e;
}
var e7 = C3n;
function Y8t(t) {
  let e = {
    "!": "%21",
    "'": "%27",
    "(": "%28",
    ")": "%29",
    "~": "%7E",
    "%20": "+"
  };
  return encodeURIComponent(t).replace(/[!'()~]|%20/g, function (n) {
    return e[n];
  });
}
function K8t(t, e) {
  this._pairs = [], t && e7(t, this, e);
}
var W8t = K8t.prototype;
W8t.append = function (e, r) {
  this._pairs.push([e, r]);
};
W8t.toString = function (e) {
  let r = e ? n => e.call(this, n, Y8t) : Y8t;
  return this._pairs.map(function (i) {
    return r(i[0]) + "=" + r(i[1]);
  }, "").join("&");
};
var J8t = K8t;
function T3n(t) {
  return encodeURIComponent(t).replace(/%3A/gi, ":").replace(/%24/g, "$").replace(/%2C/gi, ",").replace(/%20/g, "+");
}
function a3(t, e, r) {
  if (!e) return t;
  t = t || "";
  let n = pe.isFunction(r) ? {
      serialize: r
    } : r,
    i = pe.getSafeProp(n, "encode") || T3n,
    s = pe.getSafeProp(n, "serialize"),
    a;
  if (s ? a = s(e, n) : a = pe.isURLSearchParams(e) ? e.toString() : new J8t(e, n).toString(i), a) {
    let o = t.indexOf("#");
    o !== -1 && (t = t.slice(0, o)), t += (t.indexOf("?") === -1 ? "?" : "&") + a;
  }
  return t;
}
var C9e = class {
  constructor() {
    this.handlers = [];
  }
  use(e, r, n) {
    return this.handlers.push({
      fulfilled: e,
      rejected: r,
      synchronous: n ? n.synchronous : !1,
      runWhen: n ? n.runWhen : null
    }), this.handlers.length - 1;
  }
  eject(e) {
    this.handlers[e] && (this.handlers[e] = null);
  }
  clear() {
    this.handlers && (this.handlers = []);
  }
  forEach(e) {
    pe.forEach(this.handlers, function (n) {
      n !== null && e(n);
    });
  }
};
var T9e = C9e;
var t7 = {
  silentJSONParsing: !0,
  forcedJSONParsing: !0,
  clarifyTimeoutError: !1,
  legacyInterceptorReqResOrdering: !0,
  advertiseZstdAcceptEncoding: !1,
  validateStatusUndefinedResolves: !0
};
var t9t = He(require("crypto"), 1);
var X8t = He(require("url"), 1);
var Z8t = X8t.default.URLSearchParams;
var R9e = "abcdefghijklmnopqrstuvwxyz";
var e9t = "0123456789";
var r9t = {
  DIGIT: e9t,
  ALPHA: R9e,
  ALPHA_DIGIT: R9e + R9e.toUpperCase() + e9t
};
var R3n = (t = 16, e = r9t.ALPHA_DIGIT) => {
  let r = "",
    {
      length: n
    } = e,
    i = new Uint32Array(t);
  t9t.default.randomFillSync(i);
  for (let s = 0; s < t; s++) r += e[i[s] % n];
  return r;
};
var n9t = {
  isNode: !0,
  classes: {
    URLSearchParams: Z8t,
    FormData: VY,
    Blob: typeof Blob < "u" && Blob || null
  },
  ALPHABET: r9t,
  generateString: R3n,
  protocols: ["http", "https", "file", "data"]
};
var P9e = {};
ui(P9e, {
  hasBrowserEnv: () => D9e,
  hasStandardBrowserEnv: () => N3n,
  hasStandardBrowserWebWorkerEnv: () => D3n,
  navigator: () => N9e,
  origin: () => P3n
});
var D9e = typeof window < "u" && typeof document < "u";
var N9e = typeof navigator == "object" && navigator || void 0;
var N3n = D9e && (!N9e || ["ReactNative", "NativeScript", "NS"].indexOf(N9e.product) < 0);
var D3n = typeof WorkerGlobalScope < "u" && self instanceof WorkerGlobalScope && typeof self.importScripts == "function";
var P3n = D9e && window.location.href || "http://localhost";
var ii = {
  ...P9e,
  ...n9t
};
function O9e(t, e) {
  return e7(t, new ii.classes.URLSearchParams(), {
    visitor: function (r, n, i, s) {
      return ii.isNode && pe.isBuffer(r) ? (this.append(n, r.toString("base64")), !1) : s.defaultVisitor.apply(this, arguments);
    },
    ...e
  });
}
var i9t = w9e;
function s9t(t) {
  if (t > i9t) throw new Xe("FormData field is too deeply nested (" + t + " levels). Max depth: " + i9t, Xe.ERR_FORM_DATA_DEPTH_EXCEEDED);
}
function O3n(t) {
  let e = [],
    r = /[^.[\]]+|\[([^.[\]]*)]/g,
    n;
  for (; (n = r.exec(t)) !== null;) s9t(e.length), e.push(n[0] === "[]" ? "" : n[1] || n[0]);
  return e;
}
function k3n(t) {
  let e = {},
    r = Object.keys(t),
    n,
    i = r.length,
    s;
  for (n = 0; n < i; n++) s = r[n], e[s] = t[s];
  return e;
}
function B3n(t) {
  function e(r, n, i, s) {
    s9t(s);
    let a = r[s++];
    if (a === "__proto__") return !0;
    let o = Number.isFinite(+a),
      c = s >= r.length;
    return a = !a && pe.isArray(i) ? i.length : a, c ? (pe.hasOwnProp(i, a) ? i[a] = pe.isArray(i[a]) ? i[a].concat(n) : [i[a], n] : i[a] = n, !o) : ((!pe.hasOwnProp(i, a) || !pe.isObject(i[a])) && (i[a] = []), e(r, n, i[a], s) && pe.isArray(i[a]) && (i[a] = k3n(i[a])), !o);
  }
  if (pe.isFormData(t) && pe.isFunction(t.entries)) {
    let r = {};
    return pe.forEachEntry(t, (n, i) => {
      e(O3n(n), i, r, 0);
    }), r;
  }
  return null;
}
var QY = B3n;
var gS = (t, e) => t != null && pe.hasOwnProp(t, e) ? t[e] : void 0;
function M3n(t, e, r) {
  if (pe.isString(t)) try {
    return (e || JSON.parse)(t), pe.trim(t);
  } catch (n) {
    if (n.name !== "SyntaxError") throw n;
  }
  return (r || JSON.stringify)(t);
}
var k9e = {
  transitional: t7,
  adapter: ["xhr", "http", "fetch"],
  transformRequest: [function (e, r) {
    let n = r.getContentType() || "",
      i = n.indexOf("application/json") > -1,
      s = pe.isObject(e);
    if (s && pe.isHTMLForm(e) && (e = new FormData(e)), pe.isFormData(e)) return i ? JSON.stringify(QY(e)) : e;
    if (pe.isArrayBuffer(e) || pe.isBuffer(e) || pe.isStream(e) || pe.isFile(e) || pe.isBlob(e) || pe.isReadableStream(e)) return e;
    if (pe.isArrayBufferView(e)) return e.buffer;
    if (pe.isURLSearchParams(e)) return r.setContentType("application/x-www-form-urlencoded;charset=utf-8", !1), e.toString();
    let o;
    if (s) {
      let c = gS(this, "formSerializer");
      if (n.indexOf("application/x-www-form-urlencoded") > -1) return O9e(e, c).toString();
      if ((o = pe.isFileList(e)) || n.indexOf("multipart/form-data") > -1) {
        let u = gS(this, "env"),
          x = u && u.FormData;
        return e7(o ? {
          "files[]": e
        } : e, x && new x(), c);
      }
    }
    return s || i ? (r.setContentType("application/json", !1), M3n(e)) : e;
  }],
  transformResponse: [function (e) {
    let r = gS(this, "transitional") || k9e.transitional,
      n = r && r.forcedJSONParsing,
      i = gS(this, "responseType"),
      s = i === "json";
    if (pe.isResponse(e) || pe.isReadableStream(e)) return e;
    if (e && pe.isString(e) && (n && !i || s)) {
      let o = !(r && r.silentJSONParsing) && s;
      try {
        return JSON.parse(e, gS(this, "parseReviver"));
      } catch (c) {
        if (o) throw c.name === "SyntaxError" ? Xe.from(c, Xe.ERR_BAD_RESPONSE, this, null, gS(this, "response")) : c;
      }
    }
    return e;
  }],
  timeout: 0,
  xsrfCookieName: "XSRF-TOKEN",
  xsrfHeaderName: "X-XSRF-TOKEN",
  maxContentLength: -1,
  maxBodyLength: -1,
  env: {
    FormData: ii.classes.FormData,
    Blob: ii.classes.Blob
  },
  validateStatus: function (e) {
    return e >= 200 && e < 300;
  },
  headers: {
    common: {
      Accept: "application/json, text/plain, */*",
      "Content-Type": void 0
    }
  }
};
pe.forEach(["delete", "get", "head", "post", "put", "patch", "query"], t => {
  k9e.headers[t] = {};
});
var yS = k9e;
function BP(t, e) {
  let r = this || yS,
    n = e || r,
    i = ms.from(n.headers),
    s = n.data;
  return pe.forEach(t, function (o) {
    s = o.call(r, s, i.normalize(), e ? e.status : void 0);
  }), i.normalize(), s;
}
function MP(t) {
  return !!(t && t.__CANCEL__);
}
var B9e = class extends Xe {
  constructor(e, r, n) {
    super(e ?? "canceled", Xe.ERR_CANCELED, r, n), this.name = "CanceledError", this.__CANCEL__ = !0;
  }
};
var fl = B9e;
function Yh(t, e, r) {
  let n = r.config.validateStatus;
  !r.status || !n || n(r.status) ? t(r) : e(new Xe("Request failed with status code " + r.status, r.status >= 400 && r.status < 500 ? Xe.ERR_BAD_REQUEST : Xe.ERR_BAD_RESPONSE, r.config, r.request, r));
}
function M9e(t) {
  return typeof t != "string" ? !1 : /^([a-z][a-z\d+\-.]*:)?\/\//i.test(t);
}
function L9e(t, e) {
  if (!e) return t;
  let r = t.length;
  for (; r > 0 && t.charCodeAt(r - 1) === 47;) r--;
  return t.slice(0, r) + "/" + e.replace(/^\/+/, "");
}
var L3n = /^https?:(?!\/\/)/i;
var U3n = /[\t\n\r]/g;
function $3n(t) {
  let e = 0;
  for (; e < t.length && t.charCodeAt(e) <= 32;) e++;
  return t.slice(e);
}
function F3n(t) {
  return $3n(t).replace(U3n, "");
}
function q3n(t) {
  return t && t.replace(/(^|&)([^=&]*=)?[^&]+/g, (e, r, n = "") => `${r}${n}${RP}`);
}
function j3n(t) {
  let e = t.replace(/^(https?:\/{0,2})[^/?#]*@/i, `$1${RP}@`),
    r = e.indexOf("#"),
    i = (r === -1 ? e : e.slice(0, r)).replace(/([?&][^=&#]*=)[^&#]*/g, `$1${RP}`);
  return r === -1 ? i : `${i}#${q3n(e.slice(r + 1))}`;
}
function a9t(t, e) {
  if (typeof t == "string") {
    let r = F3n(t);
    if (L3n.test(r)) throw new Xe(`Invalid URL ${JSON.stringify(j3n(r))}: missing "//" after protocol`, Xe.ERR_INVALID_URL, e);
  }
}
function o3(t, e, r, n) {
  a9t(e, n);
  let i = !M9e(e);
  return t && (i || r === !1) ? (a9t(t, n), L9e(t, e)) : e;
}
var H3n = {
  ftp: 21,
  gopher: 70,
  http: 80,
  https: 443,
  ws: 80,
  wss: 443
};
function V3n(t) {
  try {
    return new URL(t);
  } catch {
    return null;
  }
}
function o9t(t) {
  var e = (typeof t == "string" ? V3n(t) : t) || {},
    r = e.protocol,
    n = e.host,
    i = e.port;
  if (typeof n != "string" || !n || typeof r != "string" || (r = r.split(":", 1)[0], n = n.replace(/:\d*$/, ""), i = parseInt(i) || H3n[r] || 0, !G3n(n, i))) return "";
  var s = U9e(r + "_proxy") || U9e("all_proxy");
  return s && s.indexOf("://") === -1 && (s = r + "://" + s), s;
}
function G3n(t, e) {
  var r = U9e("no_proxy").toLowerCase();
  return r ? r === "*" ? !1 : r.split(/[,\s]/).every(function (n) {
    if (!n) return !0;
    var i = n.match(/^(.+):(\d+)$/),
      s = i ? i[1] : n,
      a = i ? parseInt(i[2]) : 0;
    return a && a !== e ? !0 : /^[.*]/.test(s) ? (s.charAt(0) === "*" && (s = s.slice(1)), !t.endsWith(s)) : t !== s;
  }) : !0;
}
function U9e(t) {
  return process.env[t.toLowerCase()] || process.env[t.toUpperCase()] || "";
}
var yTe = He(v9t(), 1);
var bTe = He(require("http"), 1);
var ATe = He(require("https"), 1);
var cTt = He(require("http2"), 1);
var uTt = He(require("util"), 1);
var gTe = require("path");
var xTt = He(N9t(), 1);
var pl = He(require("zlib"), 1);
var Sg = "1.19.0";
function QP(t) {
  let e = /^([-+\w]{1,25}):(?:\/\/)?/.exec(t);
  return e && e[1] || "";
}
var G_n = /^([^,;]+\/[^,;]+)?((?:;[^,;=]+=[^,;]+)*)(;base64)?,([\s\S]*)$/;
function aTe(t, e, r) {
  let n = r && r.Blob || ii.classes.Blob,
    i = QP(t);
  if (e === void 0 && n && (e = !0), i === "data") {
    t = i.length ? t.slice(i.length + 1) : t;
    let s = G_n.exec(t);
    if (!s) throw new Xe("Invalid URL", Xe.ERR_INVALID_URL);
    let a = s[1],
      o = s[2],
      c = s[3] ? "base64" : "utf8",
      u = s[4],
      x = "";
    a ? x = o ? a + o : a : o && (x = "text/plain" + o);
    let l = c === "base64" ? Buffer.from(u, "base64") : Buffer.from(decodeURIComponent(u), c);
    if (e) {
      if (!n) throw new Xe("Blob is not supported", Xe.ERR_NOT_SUPPORT);
      return new n([l], {
        type: x
      });
    }
    return l;
  }
  throw new Xe("Unsupported protocol " + i, Xe.ERR_NOT_SUPPORT);
}
var Ud = He(require("stream"), 1);
var Q_n = ["content-type", "content-length"];
function zP(t, e, r) {
  if (r !== "content-only") {
    t.set(e);
    return;
  }
  Object.entries(e || {}).forEach(([n, i]) => {
    Q_n.includes(n.toLowerCase()) && t.set(n, i);
  });
}
var D9t = He(require("stream"), 1);
var oTe = Symbol("internals");
var cTe = class extends D9t.default.Transform {
  constructor(e) {
    e = pe.toFlatObject(e, {
      maxRate: 0,
      chunkSize: 64 * 1024,
      minChunkSize: 100,
      timeWindow: 500,
      ticksRate: 2,
      samplesCount: 15
    }, null, (n, i) => !pe.isUndefined(i[n])), super({
      readableHighWaterMark: e.chunkSize
    });
    let r = this[oTe] = {
      timeWindow: e.timeWindow,
      chunkSize: e.chunkSize,
      maxRate: e.maxRate,
      minChunkSize: e.minChunkSize,
      bytesSeen: 0,
      isCaptured: !1,
      notifiedBytesLoaded: 0,
      ts: Date.now(),
      bytes: 0,
      onReadCallback: null
    };
    this.on("newListener", n => {
      n === "progress" && (r.isCaptured || (r.isCaptured = !0));
    });
  }
  _read(e) {
    let r = this[oTe];
    return r.onReadCallback && r.onReadCallback(), super._read(e);
  }
  _transform(e, r, n) {
    let i = this[oTe],
      s = i.maxRate,
      a = this.readableHighWaterMark,
      o = i.timeWindow,
      c = 1e3 / o,
      u = s / c,
      x = i.minChunkSize !== !1 ? Math.max(i.minChunkSize, u * .01) : 0,
      l = (f, p) => {
        let h = Buffer.byteLength(f);
        i.bytesSeen += h, i.bytes += h, i.isCaptured && this.emit("progress", i.bytesSeen), this.push(f) ? process.nextTick(p) : i.onReadCallback = () => {
          i.onReadCallback = null, process.nextTick(p);
        };
      },
      d = (f, p) => {
        let h = Buffer.byteLength(f),
          m = null,
          g = a,
          y,
          b = 0;
        if (s) {
          let A = Date.now();
          (!i.ts || (b = A - i.ts) >= o) && (i.ts = A, y = u - i.bytes, i.bytes = y < 0 ? -y : 0, b = 0), y = u - i.bytes;
        }
        if (s) {
          if (y <= 0) return setTimeout(() => {
            p(null, f);
          }, o - b);
          y < g && (g = y);
        }
        g && h > g && h - g > x && (m = f.subarray(g), f = f.subarray(0, g)), l(f, m ? () => {
          process.nextTick(p, null, m);
        } : p);
      };
    d(e, function f(p, h) {
      if (p) return n(p);
      h ? d(h, f) : n(null);
    });
  }
};
var uTe = cTe;
var lTt = require("events");
var O9t = He(require("util"), 1);
var k9t = require("stream");
var {
  asyncIterator: P9t
} = Symbol;
var z_n = async function* (t) {
  t.stream ? yield* t.stream() : t.arrayBuffer ? yield await t.arrayBuffer() : t[P9t] ? yield* t[P9t]() : yield t;
};
var XY = z_n;
var Y_n = ii.ALPHABET.ALPHA_DIGIT + "-_";
var YP = typeof TextEncoder == "function" ? new TextEncoder() : new O9t.default.TextEncoder();
var d3 = `\r
`;
var K_n = YP.encode(d3);
var W_n = 2;
var xTe = class {
  constructor(e, r) {
    let {
        escapeName: n
      } = this.constructor,
      i = pe.isString(r),
      s = `Content-Disposition: form-data; name="${n(e)}"${!i && r.name ? `; filename="${n(r.name)}"` : ""}${d3}`;
    if (i) r = YP.encode(String(r).replace(/\r?\n|\r\n?/g, d3));else {
      let a = String(r.type || "application/octet-stream").replace(/[\r\n]/g, "");
      s += `Content-Type: ${a}${d3}`;
    }
    this.headers = YP.encode(s + d3), this.contentLength = i ? r.byteLength : r.size, this.size = this.headers.byteLength + this.contentLength + W_n, this.name = e, this.value = r;
  }
  async *encode() {
    yield this.headers;
    let {
      value: e
    } = this;
    pe.isTypedArray(e) ? yield e : yield* XY(e), yield K_n;
  }
  static escapeName(e) {
    return String(e).replace(/[\r\n"]/g, r => ({
      "\r": "%0D",
      "\n": "%0A",
      "\"": "%22"
    })[r]);
  }
};
var J_n = (t, e, r) => {
  let {
    tag: n = "form-data-boundary",
    size: i = 25,
    boundary: s = n + "-" + ii.generateString(i, Y_n)
  } = r || {};
  if (!pe.isFormData(t)) throw new TypeError("FormData instance required");
  if (s.length < 1 || s.length > 70) throw new Error("boundary must be 1-70 characters long");
  let a = YP.encode("--" + s + d3),
    o = YP.encode("--" + s + "--" + d3),
    c = o.byteLength,
    u = Array.from(t.entries()).map(([l, d]) => {
      let f = new xTe(l, d);
      return c += f.size, f;
    });
  c += a.byteLength * u.length, c = pe.toFiniteNumber(c);
  let x = {
    "Content-Type": `multipart/form-data; boundary=${s}`
  };
  return Number.isFinite(c) && (x["Content-Length"] = c), e && e(x), k9t.Readable.from(async function* () {
    for (let l of u) yield a, yield* l.encode();
    yield o;
  }());
};
var B9t = J_n;
var M9t = He(require("stream"), 1);
var lTe = class extends M9t.default.Transform {
  __transform(e, r, n) {
    this.push(e), n();
  }
  _transform(e, r, n) {
    if (e.length !== 0 && (this._transform = this.__transform, e[0] !== 120)) {
      let i = Buffer.alloc(2);
      i[0] = 120, i[1] = 156, this.push(i, r);
    }
    this.__transform(e, r, n);
  }
};
var L9t = lTe;
var U9t = He(require("http2"), 1);
var $9t = He(require("util"), 1);
var dTe = class {
  constructor() {
    this.sessions = Object.create(null);
  }
  getSession(e, r) {
    r = Object.assign({
      sessionTimeout: 1e3
    }, r);
    let n = this.sessions[e];
    if (n) {
      let l = n.length;
      for (let d = 0; d < l; d++) {
        let [f, p] = n[d];
        if (!f.destroyed && !f.closed && $9t.default.isDeepStrictEqual(p, r)) return f;
      }
    }
    let i = U9t.default.connect(e, r),
      s,
      a,
      o = () => {
        if (s) return;
        s = !0, a && (clearTimeout(a), a = null);
        let l = n,
          d = l.length,
          f = d;
        for (; f--;) if (l[f][0] === i) {
          d === 1 ? delete this.sessions[e] : l.splice(f, 1), i.closed || i.close();
          return;
        }
      },
      c = i.request,
      {
        sessionTimeout: u
      } = r;
    if (u != null) {
      let l = 0;
      i.request = function () {
        let d = c.apply(this, arguments);
        return l++, a && (clearTimeout(a), a = null), d.once("close", () => {
          --l || (a = setTimeout(() => {
            a = null, o();
          }, u));
        }), d;
      };
    }
    i.once("close", o);
    let x = [i, r];
    return n ? n.push(x) : n = this.sessions[e] = [x], i;
  }
};
var F9t = dTe;
var X_n = (t, e) => pe.isAsyncFn(t) ? function (...r) {
  let n = r.pop();
  t.apply(this, r).then(i => {
    try {
      e ? n(null, ...e(i)) : n(null, i);
    } catch (s) {
      n(s);
    }
  }, n);
} : t;
var q9t = X_n;
var Z_n = new Set(["localhost", "0.0.0.0"]);
var V9t = t => {
  let e = t.split(".");
  return e.length !== 4 || e[0] !== "127" ? !1 : e.every(r => /^\d+$/.test(r) && Number(r) >= 0 && Number(r) <= 255);
};
var fTe = t => {
  if (/^0[xX][0-9a-fA-F]+$/.test(t)) {
    let e = parseInt(t.slice(2), 16);
    return Number.isFinite(e) ? e : null;
  }
  if (t.length > 1 && /^0[0-7]+$/.test(t)) {
    let e = parseInt(t, 8);
    return Number.isFinite(e) ? e : null;
  }
  if (t.length > 1 && /^0[0-9]+$/.test(t)) return null;
  if (/^[0-9]+$/.test(t)) {
    let e = parseInt(t, 10);
    return Number.isFinite(e) ? e : null;
  }
  return null;
};
var eEn = t => {
  if (typeof t != "string" || !t || t.indexOf(":") !== -1) return t;
  let e = t;
  if (e.charAt(0) === "[" && e.charAt(e.length - 1) === "]" && (e = e.slice(1, -1)), e = e.replace(/\.+$/, ""), !/^[0-9.xXa-fA-F]+$/.test(e)) return t;
  let r = e.split(".");
  if (r.some(x => x === "")) return t;
  if (r.length === 4) {
    let x = r.map(fTe);
    return x.some(l => l === null || l < 0 || l > 255) ? t : x.join(".");
  }
  if (r.length > 4 || r.length === 1) return t;
  let n = r.slice(0, -1),
    i = r[r.length - 1],
    s = 4 - n.length,
    a = fTe(i);
  if (a === null) return t;
  let o = (1 << 8 * s) - 1;
  if (a < 0 || a > o) return t;
  let c = new Array(s).fill(0);
  for (let x = s - 1, l = a; x >= 0; x--, l >>= 8) c[x] = l & 255;
  let u = n.map(fTe);
  return u.some(x => x === null || x < 0 || x > 255) ? t : [...u, ...c].join(".");
};
var pTe = t => /^0{1,4}$/.test(t);
var tEn = t => {
  if (t === "::") return !0;
  let e = t.indexOf("::");
  if (e !== -1) {
    if (e !== t.lastIndexOf("::")) return !1;
    let n = t.slice(0, e),
      i = t.slice(e + 2),
      s = n ? n.split(":") : [],
      a = i ? i.split(":") : [];
    return s.length + a.length < 8 && s.every(pTe) && a.every(pTe);
  }
  let r = t.split(":");
  return r.length === 8 && r.every(pTe);
};
var rEn = t => {
  if (t === "::1") return !0;
  let e = t.match(/^::ffff:(\d+\.\d+\.\d+\.\d+)$/i);
  if (e) return V9t(e[1]);
  let r = t.match(/^::ffff:([0-9a-f]{1,4}):([0-9a-f]{1,4})$/i);
  if (r) {
    let i = parseInt(r[1], 16);
    return i >= 32512 && i <= 32767;
  }
  let n = t.split(":");
  if (n.length === 8) {
    for (let i = 0; i < 7; i++) if (!/^0+$/.test(n[i])) return !1;
    return /^0*1$/.test(n[7]);
  }
  return !1;
};
var j9t = t => t ? Z_n.has(t) || V9t(t) || tEn(t) ? !0 : rEn(t) : !1;
var nEn = {
  http: 80,
  https: 443,
  ws: 80,
  wss: 443,
  ftp: 21
};
var iEn = t => {
  let e = t,
    r = 0;
  if (e.charAt(0) === "[") {
    let s = e.indexOf("]");
    if (s !== -1) {
      let a = e.slice(1, s),
        o = e.slice(s + 1);
      return o.charAt(0) === ":" && /^\d+$/.test(o.slice(1)) && (r = Number.parseInt(o.slice(1), 10)), [a, r];
    }
  }
  let n = e.indexOf(":"),
    i = e.lastIndexOf(":");
  return n !== -1 && n === i && /^\d+$/.test(e.slice(i + 1)) && (r = Number.parseInt(e.slice(i + 1), 10), e = e.slice(0, i)), [e, r];
};
var sEn = /^(?:::|(?:0{1,4}:){1,4}:|(?:0{1,4}:){5})ffff:(\d+\.\d+\.\d+\.\d+)$/i;
var aEn = /^(?:::|(?:0{1,4}:){1,4}:|(?:0{1,4}:){5})ffff:([0-9a-f]{1,4}):([0-9a-f]{1,4})$/i;
var oEn = t => {
  if (typeof t != "string" || t.indexOf(":") === -1) return t;
  let e = t.match(sEn);
  if (e) return e[1];
  let r = t.match(aEn);
  if (r) {
    let n = parseInt(r[1], 16),
      i = parseInt(r[2], 16);
    return `${n >> 8}.${n & 255}.${i >> 8}.${i & 255}`;
  }
  return t;
};
var H9t = t => {
  if (!t) return t;
  t.charAt(0) === "[" && t.charAt(t.length - 1) === "]" && (t = t.slice(1, -1));
  let e = t.replace(/\.+$/, ""),
    r = eEn(e);
  return r !== e ? r : oEn(e);
};
function hTe(t) {
  let e;
  try {
    e = new URL(t);
  } catch {
    return !1;
  }
  let r = (process.env.no_proxy || process.env.NO_PROXY || "").toLowerCase();
  if (!r) return !1;
  if (r === "*") return !0;
  let n = Number.parseInt(e.port, 10) || nEn[e.protocol.split(":", 1)[0]] || 0,
    i = H9t(e.hostname.toLowerCase());
  return r.split(/[\s,]+/).some(s => {
    if (!s) return !1;
    if (s === "*") return !0;
    let [a, o] = iEn(s);
    return a = H9t(a), !a || o && o !== n ? !1 : (a.charAt(0) === "*" && (a = a.slice(1)), a.charAt(0) === "." ? i.endsWith(a) : i === a || j9t(i) && j9t(a));
  });
}
function cEn(t, e) {
  t = t || 10;
  let r = new Array(t),
    n = new Array(t),
    i = 0,
    s = 0,
    a;
  return e = e !== void 0 ? e : 1e3, function (c) {
    let u = Date.now(),
      x = n[s];
    a || (a = u), r[i] = c, n[i] = u;
    let l = s,
      d = 0;
    for (; l !== i;) d += r[l++], l = l % t;
    if (i = (i + 1) % t, i === s && (s = (s + 1) % t), u - a < e) return;
    let f = x && u - x;
    return f ? Math.round(d * 1e3 / f) : void 0;
  };
}
var G9t = cEn;
function uEn(t, e) {
  let r = 0,
    n = 1e3 / e,
    i,
    s,
    a = (u, x = Date.now()) => {
      r = x, i = null, s && (clearTimeout(s), s = null), t(...u);
    };
  return [(...u) => {
    let x = Date.now(),
      l = x - r;
    l >= n ? a(u, x) : (i = u, s || (s = setTimeout(() => {
      s = null, a(i);
    }, n - l)));
  }, () => i && a(i)];
}
var Q9t = uEn;
var wg = (t, e, r = 3) => {
  let n = 0,
    i = G9t(50, 250);
  return Q9t(s => {
    if (!s || typeof s.loaded != "number") return;
    let a = s.loaded,
      o = s.lengthComputable ? s.total : void 0,
      c = Math.max(0, o != null ? Math.min(a, o) : a),
      u = Math.max(0, c - n),
      x = i(u);
    n = Math.max(n, c);
    let l = {
      loaded: c,
      total: o,
      progress: o ? c / o : void 0,
      bytes: u,
      rate: x || void 0,
      estimated: x && o ? (o - c) / x : void 0,
      event: s,
      lengthComputable: o != null,
      [e ? "download" : "upload"]: !0
    };
    t(l);
  }, r);
};
var vS = (t, e) => {
  let r = t != null;
  return [n => e[0]({
    lengthComputable: r,
    total: t,
    loaded: n
  }), e[1]];
};
var IS = (t, e = pe.asap) => (...r) => e(() => t(...r));
var z9t = t => t >= 48 && t <= 57 || t >= 65 && t <= 70 || t >= 97 && t <= 102;
var K9t = (t, e, r) => e + 2 < r && z9t(t.charCodeAt(e + 1)) && z9t(t.charCodeAt(e + 2));
var Y9t = t => t <= 57 ? t - 48 : (t & 223) - 55;
var xEn = t => t >= 65 && t <= 90 || t >= 97 && t <= 122 || t >= 48 && t <= 57 || t === 43 || t === 47 || t === 45 || t === 95;
var lEn = t => t === 9 || t === 10 || t === 12 || t === 13 || t === 32;
var dEn = t => {
  let e = Math.floor(t / 4),
    r = t % 4;
  return e * 3 + (r === 2 ? 1 : r === 3 ? 2 : 0);
};
var W9t = t => {
  let e = t.length,
    r = 0;
  return e > 0 && t.charCodeAt(e - 1) === 61 && (r++, e > 1 && t.charCodeAt(e - 2) === 61 && r++), Math.floor((e - r) * 3 / 4);
};
var fEn = t => {
  let e = t.length,
    r = 0,
    n = 0,
    i = !1;
  for (let s = 0; s < e; s++) {
    let a = t.charCodeAt(s);
    if (a === 37 && K9t(t, s, e) && (a = Y9t(t.charCodeAt(s + 1)) * 16 + Y9t(t.charCodeAt(s + 2)), s += 2), !lEn(a)) {
      if (a === 61) {
        n++;
        continue;
      }
      if (!xEn(a) || n > 0) {
        i = !0;
        continue;
      }
      r++;
    }
  }
  return i || n > 2 || n > 0 && (r + n) % 4 !== 0 || r % 4 === 1 ? W9t(t) : dEn(r);
};
var J9t = (t, e) => {
  if (!t || typeof t != "string" || !t.startsWith("data:")) return 0;
  let r = t.indexOf(",");
  if (r < 0) return 0;
  let n = t.slice(5, r),
    i = t.slice(r + 1);
  if (/;base64/i.test(n)) return e(i);
  let a = 0;
  for (let o = 0, c = i.length; o < c; o++) {
    let u = i.charCodeAt(o);
    if (u === 37 && K9t(i, o, c)) a += 1, o += 2;else if (u < 128) a += 1;else if (u < 2048) a += 2;else if (u >= 55296 && u <= 56319 && o + 1 < c) {
      let x = i.charCodeAt(o + 1);
      x >= 56320 && x <= 57343 ? (a += 4, o++) : a += 3;
    } else a += 3;
  }
  return a;
};
function mTe(t) {
  let e = typeof t == "string" ? t.indexOf("#") : -1;
  return J9t(e === -1 ? t : t.slice(0, e), fEn);
}
function X9t(t) {
  return J9t(t, W9t);
}
var Z9t = {
  flush: pl.default.constants.Z_SYNC_FLUSH,
  finishFlush: pl.default.constants.Z_SYNC_FLUSH
};
var pEn = {
  flush: pl.default.constants.BROTLI_OPERATION_FLUSH,
  finishFlush: pl.default.constants.BROTLI_OPERATION_FLUSH
};
var hEn = {
  flush: pl.default.constants.ZSTD_e_flush,
  finishFlush: pl.default.constants.ZSTD_e_flush
};
var dTt = pe.isFunction(pl.default.createBrotliDecompress);
var fTt = pe.isFunction(pl.default.createZstdDecompress);
var pTt = "gzip, compress, deflate" + (dTt ? ", br" : "");
var mEn = pTt + (fTt ? ", zstd" : "");
var eTt = typeof process < "u" && process.nextTick ? process.nextTick.bind(process) : pe.asap;
var {
  http: gEn,
  https: yEn
} = xTt.default;
var _Te = /https:?/;
var tTt = Symbol("axios.http.socketListener");
var ZY = Symbol("axios.http.currentReq");
var hTt = Symbol("axios.http.installedTunnel");
var bEn = new Map();
var rTt = new WeakMap();
var nTt = {
  22: 21,
  24: 5
};
function AEn(t = process.versions && process.versions.node) {
  if (!t) return !1;
  let [e, r] = t.split(".").map(n => Number(n));
  return !Number.isInteger(e) || !Number.isInteger(r) ? !1 : e > 24 ? !0 : nTt[e] != null && r >= nTt[e];
}
function _En(t, e = process.versions && process.versions.node) {
  if (!AEn(e)) return !1;
  let r = t && t.options;
  return !!(r && pe.hasOwnProp(r, "proxyEnv") && r.proxyEnv != null);
}
function EEn(t, e, r) {
  return _Te.test(t.protocol) ? r || ATe.default.globalAgent : e || bTe.default.globalAgent;
}
function vEn(t, e) {
  let r = t.protocol + "//" + t.hostname + ":" + (t.port || "") + "#" + (t.auth || ""),
    n = e ? rTt.get(e) || rTt.set(e, new Map()).get(e) : bEn,
    i = n.get(r);
  if (i) return i;
  let s = e && e.options ? {
    ...e.options,
    ...t
  } : t;
  if (i = new yTe.default(s), e && e.options) {
    let a = {
        ...e.options
      },
      o = i.callback;
    i.callback = function (u, x) {
      return o.call(this, u, {
        ...a,
        ...x
      });
    };
  }
  return i[hTt] = !0, n.set(r, i), i;
}
var iTt = ii.protocols.map(t => t + ":");
var sTt = t => {
  if (!pe.isString(t)) return t;
  try {
    return decodeURIComponent(t);
  } catch {
    return t;
  }
};
var aTt = (t, [e, r]) => (t.on("end", r).on("error", r), e);
var IEn = new F9t();
function SEn(t, e, r) {
  t.beforeRedirects.proxy && t.beforeRedirects.proxy(t), t.beforeRedirects.auth && t.beforeRedirects.auth(t), t.beforeRedirects.sensitiveHeaders && t.beforeRedirects.sensitiveHeaders(t, r), t.beforeRedirects.config && t.beforeRedirects.config(t, e, r);
}
function wEn(t, e) {
  t && Object.keys(t).forEach(r => {
    e.has(r.toLowerCase()) && delete t[r];
  });
}
function CEn(t, e) {
  if (!e) return !1;
  try {
    return new URL(e.url).origin === new URL(t.href).origin;
  } catch {
    return !1;
  }
}
function mTt(t, e, r, n, i, s) {
  let a = e,
    o = EEn(t, s, i);
  if (!a && a !== !1 && !_En(o)) {
    let c = o9t(r);
    c && (hTe(r) || (a = new URL(c)));
  }
  if (n && t.headers) for (let c of Object.keys(t.headers)) c.toLowerCase() === "proxy-authorization" && delete t.headers[c];
  if (n && t.agent && t.agent[hTt] && (t.agent = void 0), a) {
    let c = a instanceof URL,
      u = p => c || pe.hasOwnProp(a, p) ? a[p] : void 0,
      x = u("username"),
      l = u("password"),
      d = pe.hasOwnProp(a, "auth") ? a.auth : void 0;
    if (x && (d = (x || "") + ":" + (l || "")), d) {
      let p = typeof d == "object",
        h = p && pe.hasOwnProp(d, "username") ? d.username : void 0,
        m = p && pe.hasOwnProp(d, "password") ? d.password : void 0;
      if (!!(h || m)) d = (h || "") + ":" + (m || "");else if (p) throw new Xe("Invalid proxy authorization", Xe.ERR_BAD_OPTION, {
        proxy: a
      });
    }
    if (_Te.test(t.protocol)) {
      if (!(i instanceof yTe.default)) {
        let p = u("hostname") || u("host"),
          h = u("port"),
          m = u("protocol"),
          g = m ? m.includes(":") ? m : `${m}:` : "http:",
          y = p && p.includes(":") && !p.startsWith("[") ? `[${p}]` : p,
          b = new URL(`${g}//${y}${h ? ":" + h : ""}`),
          A = {
            protocol: b.protocol,
            hostname: b.hostname.replace(/^\[|\]$/g, ""),
            port: b.port,
            auth: d && typeof d == "string" ? d : void 0
          };
        b.protocol === "https:" && (A.ALPNProtocols = ["http/1.1"]);
        let _ = vEn(A, i);
        t.agent = _, t.agents && (t.agents.https = _);
      }
    } else {
      if (d) {
        let g = Buffer.from(d, "utf8").toString("base64");
        t.headers["Proxy-Authorization"] = "Basic " + g;
      }
      let p = !1;
      for (let g of Object.keys(t.headers)) if (g.toLowerCase() === "host") {
        p = !0;
        break;
      }
      p || (t.headers.host = t.hostname + (t.port ? ":" + t.port : ""));
      let h = u("hostname") || u("host");
      t.hostname = h, t.host = h, t.port = u("port"), t.path = r;
      let m = u("protocol");
      m && (t.protocol = m.includes(":") ? m : `${m}:`);
    }
  }
  t.beforeRedirects.proxy = function (u) {
    mTt(u, e, u.href, !0, i, s);
  };
}
var TEn = typeof process < "u" && pe.kindOf(process) === "process";
var REn = t => new Promise((e, r) => {
  let n,
    i,
    s = (c, u) => {
      i || (i = !0, n && n(c, u));
    },
    a = c => {
      s(c), e(c);
    },
    o = c => {
      s(c, !0), r(c);
    };
  t(a, o, c => n = c).catch(o);
});
var NEn = ({
  address: t,
  family: e
}) => {
  if (!pe.isString(t)) throw TypeError("address must be a string");
  return {
    address: t,
    family: e || (t.indexOf(".") < 0 ? 6 : 4)
  };
};
var oTt = (t, e) => NEn(pe.isObject(t) ? t : {
  address: t,
  family: e
});
var DEn = {
  request(t, e) {
    let r = t.protocol + "//" + t.hostname + ":" + (t.port || (t.protocol === "https:" ? 443 : 80)),
      {
        http2Options: n,
        headers: i
      } = t,
      s = IEn.getSession(r, n),
      {
        HTTP2_HEADER_SCHEME: a,
        HTTP2_HEADER_METHOD: o,
        HTTP2_HEADER_PATH: c,
        HTTP2_HEADER_STATUS: u
      } = cTt.default.constants,
      x = {
        [a]: t.protocol.replace(":", ""),
        [o]: t.method,
        [c]: t.path
      };
    pe.forEach(i, (d, f) => {
      f.charAt(0) !== ":" && (x[f] = d);
    });
    let l = s.request(x);
    return l.once("response", d => {
      let f = l;
      d = Object.assign({}, d);
      let p = d[u];
      delete d[u], f.headers = d, f.statusCode = +p, e(f);
    }), l;
  }
};
var gTt = TEn && function (e) {
  return REn(async function (n, i, s) {
    let a = J => pe.getSafeProp(e, J),
      o = a("transitional") || t7,
      c = a("data"),
      u = a("lookup"),
      x = a("family"),
      l = a("httpVersion");
    l === void 0 && (l = 1);
    let d = a("http2Options"),
      f = a("httpAgent"),
      p = a("httpsAgent"),
      h = a("proxy"),
      m = a("responseType"),
      g = a("responseEncoding"),
      y = a("socketPath"),
      b = a("method").toUpperCase(),
      A = a("maxRedirects"),
      _ = a("maxBodyLength"),
      I = a("maxContentLength"),
      w = a("decompress"),
      C,
      R = !1,
      D,
      P;
    if (l = +l, Number.isNaN(l)) throw TypeError(`Invalid protocol version: '${e.httpVersion}' is not a number`);
    if (l !== 1 && l !== 2) throw TypeError(`Unsupported protocol version '${l}'`);
    let k = l === 2;
    if (u) {
      let J = q9t(u, Y => pe.isArray(Y) ? Y : [Y]);
      u = (Y, ue, _e) => {
        J(Y, ue, (de, Le, V) => {
          if (de) return _e(de);
          let K = pe.isArray(Le) ? Le.map(ce => oTt(ce)) : [oTt(Le, V)];
          ue.all ? _e(de, K) : _e(de, K[0].address, K[0].family);
        });
      };
    }
    let O = new lTt.EventEmitter();
    function $(J) {
      try {
        O.emit("abort", !J || J.type ? new fl(null, e, D) : J);
      } catch {}
    }
    function q() {
      P && (clearTimeout(P), P = null);
    }
    function G() {
      let J = a("timeout"),
        Y = J ? "timeout of " + J + "ms exceeded" : "timeout exceeded",
        ue = a("timeoutErrorMessage");
      return ue && (Y = ue), new Xe(Y, o.clarifyTimeoutError ? Xe.ETIMEDOUT : Xe.ECONNABORTED, e, D);
    }
    O.once("abort", i);
    let z = () => {
      q(), e.cancelToken && e.cancelToken.unsubscribe($), e.signal && e.signal.removeEventListener("abort", $), O.removeAllListeners();
    };
    (e.cancelToken || e.signal) && (e.cancelToken && e.cancelToken.subscribe($), e.signal && (e.signal.aborted ? $() : e.signal.addEventListener("abort", $))), s((J, Y) => {
      if (C = !0, q(), Y) {
        R = !0, z();
        return;
      }
      let {
        data: ue
      } = J;
      if (ue instanceof Ud.default.Readable || ue instanceof Ud.default.Duplex) {
        let _e = Ud.default.finished(ue, () => {
          _e(), z();
        });
      } else z();
    });
    let se = o3(a("baseURL"), a("url"), a("allowAbsoluteUrls"), e),
      re = y ? "http://localhost" : ii.hasBrowserEnv ? ii.origin : void 0,
      oe = new URL(se, re),
      he = oe.protocol || iTt[0];
    if (he === "data:") {
      if (I > -1) {
        let Y = String(a("url") || se || "");
        if (X9t(Y) > I) return i(new Xe("maxContentLength size of " + I + " exceeded", Xe.ERR_BAD_RESPONSE, e));
      }
      let J;
      if (b !== "GET") return Yh(n, i, {
        status: 405,
        statusText: "method not allowed",
        headers: {},
        config: e
      });
      try {
        J = aTe(a("url"), m === "blob", {
          Blob: e.env && e.env.Blob
        });
      } catch (Y) {
        throw Xe.from(Y, Xe.ERR_BAD_REQUEST, e);
      }
      return m === "text" ? (J = J.toString(g), (!g || g === "utf8") && (J = pe.stripBOM(J))) : m === "stream" && (J = Ud.default.Readable.from(J)), Yh(n, i, {
        data: J,
        status: 200,
        statusText: "OK",
        headers: new ms(),
        config: e
      });
    }
    if (iTt.indexOf(he) === -1) return i(new Xe("Unsupported protocol " + he, Xe.ERR_BAD_REQUEST, e));
    let Ae = ms.from(e.headers).normalize();
    Ae.set("User-Agent", "axios/" + Sg, !1);
    let {
        onUploadProgress: ae,
        onDownloadProgress: qe
      } = e,
      ke = e.maxRate,
      Te,
      ve;
    if (pe.isSpecCompliantForm(c)) {
      let J = Ae.getContentType(/boundary=([-_\w\d]{10,70})/i);
      c = B9t(c, Y => {
        Ae.set(Y);
      }, {
        tag: `axios-${Sg}-boundary`,
        boundary: J && J[1] || void 0
      });
    } else if (pe.isFormData(c) && pe.isFunction(c.getHeaders) && c.getHeaders !== Object.prototype.getHeaders) {
      if (zP(Ae, c.getHeaders(), a("formDataHeaderPolicy")), !Ae.hasContentLength()) try {
        let J = await uTt.default.promisify(c.getLength).call(c);
        Number.isFinite(J) && J >= 0 && Ae.setContentLength(J);
      } catch {}
    } else if (pe.isBlob(c) || pe.isFile(c)) c.size && Ae.setContentType(c.type || "application/octet-stream"), Ae.setContentLength(c.size || 0), c = Ud.default.Readable.from(XY(c));else if (c && !pe.isStream(c)) {
      if (!Buffer.isBuffer(c)) if (pe.isArrayBuffer(c)) c = Buffer.from(new Uint8Array(c));else if (pe.isString(c)) c = Buffer.from(c, "utf-8");else return i(new Xe("Data after transformation must be a string, an ArrayBuffer, a Buffer, or a Stream", Xe.ERR_BAD_REQUEST, e));
      if (Ae.setContentLength(c.length, !1), _ > -1 && c.length > _) return i(new Xe("Request body larger than maxBodyLength limit", Xe.ERR_BAD_REQUEST, e));
    }
    let Ie = pe.toFiniteNumber(Ae.getContentLength());
    pe.isArray(ke) ? (Te = ke[0], ve = ke[1]) : Te = ve = ke, c && (ae || Te) && (pe.isStream(c) || (c = Ud.default.Readable.from(c, {
      objectMode: !1
    })), c = Ud.default.pipeline([c, new uTe({
      maxRate: pe.toFiniteNumber(Te)
    })], pe.noop), ae && c.on("progress", aTt(c, vS(Ie, wg(IS(ae, eTt), !1, 3)))));
    let U,
      F = a("auth");
    if (F) {
      let J = pe.getSafeProp(F, "username") || "",
        Y = pe.getSafeProp(F, "password") || "";
      U = J + ":" + Y;
    }
    if (!U && (oe.username || oe.password)) {
      let J = sTt(oe.username),
        Y = sTt(oe.password);
      U = J + ":" + Y;
    }
    U && Ae.delete("authorization");
    let j;
    try {
      j = a3(oe.pathname + oe.search, a("params"), a("paramsSerializer")).replace(/^\?/, "");
    } catch (J) {
      return i(Xe.from(J, Xe.ERR_BAD_REQUEST, e, null, null, {
        url: a("url"),
        exists: !0
      }));
    }
    Ae.set("Accept-Encoding", pe.hasOwnProp(o, "advertiseZstdAcceptEncoding") && o.advertiseZstdAcceptEncoding === !0 ? mEn : pTt, !1);
    let W = Object.assign(Object.create(null), {
      path: j,
      method: b,
      headers: lS(Ae),
      agents: {
        http: f,
        https: p
      },
      auth: U,
      protocol: he,
      family: x,
      beforeRedirect: SEn,
      beforeRedirects: Object.create(null),
      http2Options: d
    });
    if (!pe.isUndefined(u) && (W.lookup = u), y) {
      if (typeof y != "string") return i(new Xe("socketPath must be a string", Xe.ERR_BAD_OPTION_VALUE, e));
      let J = a("allowedSocketPaths");
      if (J != null) {
        let Y = Array.isArray(J) ? J : [J],
          ue = (0, gTe.resolve)(y);
        if (!Y.some(de => typeof de == "string" && (0, gTe.resolve)(de) === ue)) return i(new Xe(`socketPath "${y}" is not permitted by allowedSocketPaths`, Xe.ERR_BAD_OPTION_VALUE, e));
      }
      W.socketPath = y;
    } else W.hostname = oe.hostname.startsWith("[") ? oe.hostname.slice(1, -1) : oe.hostname, W.port = oe.port, mTt(W, h, he + "//" + oe.hostname + (oe.port ? ":" + oe.port : "") + W.path, !1, p, f);
    let X,
      ee = !1,
      ie = !1,
      H = _Te.test(W.protocol);
    if (W.agent == null && (W.agent = H ? p : f), k) X = DEn;else {
      let J = a("transport");
      if (J) X = J;else if (A === 0) X = H ? ATe.default : bTe.default, ee = !0;else {
        ie = !0, W.sensitiveHeaders = [], A && (W.maxRedirects = A);
        let Y = a("beforeRedirect");
        if (Y && (W.beforeRedirects.config = Y), U) {
          let _e = oe.origin,
            de = U;
          W.beforeRedirects.auth = function (V) {
            try {
              new URL(V.href).origin === _e && (V.auth = de);
            } catch {}
          };
        }
        let ue = a("sensitiveHeaders");
        if (ue != null) {
          if (!pe.isArray(ue)) return i(new Xe("sensitiveHeaders must be an array of strings", Xe.ERR_BAD_OPTION_VALUE, e));
          let _e = new Set();
          for (let de of ue) {
            if (!pe.isString(de)) return i(new Xe("sensitiveHeaders must be an array of strings", Xe.ERR_BAD_OPTION_VALUE, e));
            _e.add(de.toLowerCase());
          }
          _e.size && (W.sensitiveHeaders = Array.from(_e), W.beforeRedirects.sensitiveHeaders = function (Le, V) {
            CEn(Le, V) || wEn(Le.headers, _e);
          });
        }
        X = H ? yEn : gEn;
      }
    }
    _ > -1 ? W.maxBodyLength = _ : W.maxBodyLength = 1 / 0, W.insecureHTTPParser = !!a("insecureHTTPParser"), D = X.request(W, function (Y) {
      if (q(), D.destroyed) return;
      let ue = [Y],
        _e = pe.toFiniteNumber(Y.headers["content-length"]);
      if (qe || ve) {
        let K = new uTe({
          maxRate: pe.toFiniteNumber(ve)
        });
        qe && K.on("progress", aTt(K, vS(_e, wg(IS(qe, eTt), !0, 3)))), ue.push(K);
      }
      let de = Y,
        Le = Y.req || D;
      if (w !== !1 && Y.headers["content-encoding"]) switch ((b === "HEAD" || Y.statusCode === 204) && delete Y.headers["content-encoding"], (Y.headers["content-encoding"] || "").toLowerCase()) {
        case "gzip":
        case "x-gzip":
        case "compress":
        case "x-compress":
          ue.push(pl.default.createUnzip(Z9t)), delete Y.headers["content-encoding"];
          break;
        case "deflate":
          ue.push(new L9t()), ue.push(pl.default.createUnzip(Z9t)), delete Y.headers["content-encoding"];
          break;
        case "br":
          dTt && (ue.push(pl.default.createBrotliDecompress(pEn)), delete Y.headers["content-encoding"]);
          break;
        case "zstd":
          fTt && (ue.push(pl.default.createZstdDecompress(hEn)), delete Y.headers["content-encoding"]);
          break;
      }
      de = ue.length > 1 ? Ud.default.pipeline(ue, pe.noop) : ue[0];
      let V = {
        status: Y.statusCode,
        statusText: Y.statusMessage,
        headers: new ms(Y.headers),
        config: e,
        request: Le
      };
      if (m === "stream") {
        if (I > -1) {
          let K = I,
            ce = de;
          async function* xe() {
            let ye = 0;
            for await (let Ee of ce) {
              if (ye += Ee.length, ye > K) throw new Xe("maxContentLength size of " + K + " exceeded", Xe.ERR_BAD_RESPONSE, e, Le);
              yield Ee;
            }
          }
          de = Ud.default.Readable.from(xe(), {
            objectMode: !1
          });
        }
        V.data = de, Yh(n, i, V);
      } else {
        let K = [],
          ce = 0;
        de.on("data", function (ye) {
          K.push(ye), ce += ye.length, I > -1 && ce > I && (R = !0, de.destroy(), $(new Xe("maxContentLength size of " + I + " exceeded", Xe.ERR_BAD_RESPONSE, e, Le)));
        }), de.on("aborted", function () {
          if (R) return;
          let ye = new Xe("stream has been aborted", Xe.ERR_BAD_RESPONSE, e, Le, V);
          de.destroy(ye), i(ye);
        }), de.on("error", function (ye) {
          R || i(Xe.from(ye, null, e, Le, V));
        }), de.on("end", function () {
          try {
            let ye = K.length === 1 ? K[0] : Buffer.concat(K);
            m !== "arraybuffer" && (ye = ye.toString(g), (!g || g === "utf8") && (ye = pe.stripBOM(ye))), V.data = ye;
          } catch (ye) {
            return i(Xe.from(ye, null, e, V.request, V));
          }
          Yh(n, i, V);
        });
      }
      O.once("abort", K => {
        de.destroyed || (de.emit("error", K), de.destroy());
      });
    }), O.once("abort", J => {
      D.close ? D.close() : D.destroy(J);
    }), D.on("error", function (Y) {
      i(Xe.from(Y, null, e, D));
    });
    let Z = new Set();
    if (D.on("socket", function (Y) {
      typeof Y.setKeepAlive == "function" && Y.setKeepAlive(!0, 1e3 * 60), Y[tTt] || (Y.on("error", function (_e) {
        let de = Y[ZY];
        de && !de.destroyed && de.destroy(_e);
      }), Y[tTt] = !0), Y[ZY] = D, Z.add(Y);
    }), D.once("close", function () {
      q();
      for (let Y of Z) Y[ZY] === D && (Y[ZY] = null);
      Z.clear();
    }), a("timeout")) {
      let J = parseInt(a("timeout"), 10);
      if (Number.isNaN(J)) {
        $(new Xe("error trying to parse `config.timeout` to int", Xe.ERR_BAD_OPTION_VALUE, e, D));
        return;
      }
      let Y = function () {
        C || $(G());
      };
      ee && J > 0 && (P = setTimeout(Y, J)), D.setTimeout(J, Y);
    } else D.setTimeout(0);
    if (pe.isStream(c)) {
      let J = !1,
        Y = !1;
      c.on("end", () => {
        J = !0;
      }), c.once("error", _e => {
        Y = !0, D.destroy(_e);
      }), c.on("close", () => {
        !J && !Y && $(new fl("Request stream has been aborted", e, D));
      });
      let ue = c;
      if (_ > -1 && !ie) {
        let _e = _,
          de = 0;
        ue = Ud.default.pipeline([c, new Ud.default.Transform({
          transform(Le, V, K) {
            if (de += Le.length, de > _e) return K(new Xe("Request body larger than maxBodyLength limit", Xe.ERR_BAD_REQUEST, e, D));
            K(null, Le);
          }
        })], pe.noop), ue.on("error", Le => {
          D.destroyed || D.destroy(Le);
        });
      }
      ue.pipe(D);
    } else c && D.write(c), D.end();
  });
};
var yTt = ii.hasStandardBrowserEnv ? ((t, e) => r => (r = new URL(r, ii.origin), t.protocol === r.protocol && t.host === r.host && (e || t.port === r.port)))(new URL(ii.origin), ii.navigator && /(msie|trident)/i.test(ii.navigator.userAgent)) : () => !0;
var bTt = ii.hasStandardBrowserEnv ? {
  write(t, e, r, n, i, s, a) {
    if (typeof document > "u") return;
    let o = [`${t}=${encodeURIComponent(e)}`];
    pe.isNumber(r) && o.push(`expires=${new Date(r).toUTCString()}`), pe.isString(n) && o.push(`path=${n}`), pe.isString(i) && o.push(`domain=${i}`), s === !0 && o.push("secure"), pe.isString(a) && o.push(`SameSite=${a}`), document.cookie = o.join("; ");
  },
  read(t) {
    if (typeof document > "u") return null;
    let e = document.cookie.split(";");
    for (let r = 0; r < e.length; r++) {
      let n = e[r].replace(/^\s+/, ""),
        i = n.indexOf("=");
      if (i !== -1 && n.slice(0, i) === t) try {
        return decodeURIComponent(n.slice(i + 1));
      } catch {
        return n.slice(i + 1);
      }
    }
    return null;
  },
  remove(t) {
    this.write(t, "", Date.now() - 864e5, "/");
  }
} : {
  write() {},
  read() {
    return null;
  },
  remove() {}
};
var ATt = t => t instanceof ms ? {
  ...t
} : t;
var PEn = t => Object.getOwnPropertySymbols && Object.getOwnPropertyDescriptor ? Object.keys(t).concat(Object.getOwnPropertySymbols(t).filter(e => Object.getOwnPropertyDescriptor(t, e).enumerable)) : Object.keys(t);
function yp(t, e) {
  t = t || {}, e = e || {};
  let r = Object.create(null);
  Object.defineProperty(r, "hasOwnProperty", {
    __proto__: null,
    value: Object.prototype.hasOwnProperty,
    enumerable: !1,
    writable: !0,
    configurable: !0
  });
  function n(x, l, d, f) {
    return pe.isPlainObject(x) && pe.isPlainObject(l) ? pe.merge.call({
      caseless: f
    }, x, l) : pe.isPlainObject(l) ? pe.merge({}, l) : pe.isArray(l) ? l.slice() : l;
  }
  function i(x, l, d, f) {
    if (pe.isUndefined(l)) {
      if (!pe.isUndefined(x)) return n(void 0, x, d, f);
    } else return n(x, l, d, f);
  }
  function s(x, l) {
    if (!pe.isUndefined(l)) return n(void 0, l);
  }
  function a(x, l) {
    if (pe.isUndefined(l)) {
      if (!pe.isUndefined(x)) return n(void 0, x);
    } else return n(void 0, l);
  }
  function o(x) {
    let l = pe.hasOwnProp(e, "transitional") ? e.transitional : void 0;
    if (!pe.isUndefined(l)) if (pe.isPlainObject(l)) {
      if (pe.hasOwnProp(l, x)) return l[x];
    } else return;
    let d = pe.hasOwnProp(t, "transitional") ? t.transitional : void 0;
    if (pe.isPlainObject(d) && pe.hasOwnProp(d, x)) return d[x];
  }
  function c(x, l, d) {
    if (pe.hasOwnProp(e, d)) return n(x, l);
    if (pe.hasOwnProp(t, d)) return n(void 0, x);
  }
  let u = {
    url: s,
    method: s,
    data: s,
    baseURL: a,
    transformRequest: a,
    transformResponse: a,
    paramsSerializer: a,
    timeout: a,
    timeoutMessage: a,
    withCredentials: a,
    withXSRFToken: a,
    adapter: a,
    responseType: a,
    xsrfCookieName: a,
    xsrfHeaderName: a,
    onUploadProgress: a,
    onDownloadProgress: a,
    decompress: a,
    maxContentLength: a,
    maxBodyLength: a,
    beforeRedirect: a,
    transport: a,
    httpAgent: a,
    httpsAgent: a,
    cancelToken: a,
    socketPath: a,
    allowedSocketPaths: a,
    responseEncoding: a,
    validateStatus: c,
    headers: (x, l, d) => i(ATt(x), ATt(l), d, !0)
  };
  return pe.forEach(PEn({
    ...t,
    ...e
  }), function (l) {
    if (l === "__proto__" || l === "constructor" || l === "prototype") return;
    let d = pe.hasOwnProp(u, l) ? u[l] : i,
      f = pe.hasOwnProp(t, l) ? t[l] : void 0,
      p = pe.hasOwnProp(e, l) ? e[l] : void 0,
      h = d(f, p, l);
    pe.isUndefined(h) && d !== c || (r[l] = h);
  }), pe.hasOwnProp(e, "validateStatus") && pe.isUndefined(e.validateStatus) && o("validateStatusUndefinedResolves") === !1 && (pe.hasOwnProp(t, "validateStatus") ? r.validateStatus = n(void 0, t.validateStatus) : delete r.validateStatus), r;
}
var OEn = t => encodeURIComponent(t).replace(/%([0-9A-F]{2})/gi, (e, r) => String.fromCharCode(parseInt(r, 16)));
function kEn(t) {
  let e = yp({}, t),
    r = d => pe.hasOwnProp(e, d) ? e[d] : void 0,
    n = r("data"),
    i = r("withXSRFToken"),
    s = r("xsrfHeaderName"),
    a = r("xsrfCookieName"),
    o = r("headers"),
    c = r("auth"),
    u = r("baseURL"),
    x = r("allowAbsoluteUrls"),
    l = r("url");
  if (e.headers = o = ms.from(o), e.url = a3(o3(u, l, x, e), r("params"), r("paramsSerializer")), c) {
    let d = pe.getSafeProp(c, "username") || "",
      f = pe.getSafeProp(c, "password") || "";
    try {
      o.set("Authorization", "Basic " + btoa(d + ":" + (f ? OEn(f) : "")));
    } catch (p) {
      throw Xe.from(p, Xe.ERR_BAD_OPTION_VALUE, t);
    }
  }
  if (pe.isFormData(n) && (ii.hasStandardBrowserEnv || ii.hasStandardBrowserWebWorkerEnv || pe.isReactNative(n) ? o.setContentType(void 0) : pe.isFunction(n.getHeaders) && zP(o, n.getHeaders(), r("formDataHeaderPolicy"))), ii.hasStandardBrowserEnv && (pe.isFunction(i) && (i = i(e)), i === !0 || i == null && yTt(e.url))) {
    let f = s && a && bTt.read(a);
    f && o.set(s, f);
  }
  return e;
}
var eK = kEn;
var BEn = typeof XMLHttpRequest < "u";
var _Tt = BEn && function (t) {
  return new Promise(function (r, n) {
    let i = eK(t),
      s = i.data,
      a = ms.from(i.headers).normalize(),
      {
        responseType: o,
        onUploadProgress: c,
        onDownloadProgress: u
      } = i,
      x,
      l,
      d,
      f,
      p;
    function h() {
      f && f(), p && p(), i.cancelToken && i.cancelToken.unsubscribe(x), i.signal && i.signal.removeEventListener("abort", x);
    }
    let m = new XMLHttpRequest();
    m.open(i.method.toUpperCase(), i.url, !0), m.timeout = i.timeout;
    function g() {
      if (!m) return;
      let b = ms.from("getAllResponseHeaders" in m && m.getAllResponseHeaders()),
        _ = {
          data: !o || o === "text" || o === "json" ? m.responseText : m.response,
          status: m.status,
          statusText: m.statusText,
          headers: b,
          config: t,
          request: m
        };
      Yh(function (w) {
        r(w), h();
      }, function (w) {
        n(w), h();
      }, _), m = null;
    }
    "onloadend" in m ? m.onloadend = g : m.onreadystatechange = function () {
      !m || m.readyState !== 4 || m.status === 0 && !(m.responseURL && m.responseURL.startsWith("file:")) || setTimeout(g);
    }, m.onabort = function () {
      m && (n(new Xe("Request aborted", Xe.ECONNABORTED, t, m)), h(), m = null);
    }, m.onerror = function (A) {
      let _ = A && A.message ? A.message : "Network Error",
        I = new Xe(_, Xe.ERR_NETWORK, t, m);
      I.event = A || null, n(I), h(), m = null;
    }, m.ontimeout = function () {
      let A = i.timeout ? "timeout of " + i.timeout + "ms exceeded" : "timeout exceeded",
        _ = i.transitional || t7;
      i.timeoutErrorMessage && (A = i.timeoutErrorMessage), n(new Xe(A, _.clarifyTimeoutError ? Xe.ETIMEDOUT : Xe.ECONNABORTED, t, m)), h(), m = null;
    }, s === void 0 && a.setContentType(null), "setRequestHeader" in m && pe.forEach(lS(a), function (A, _) {
      m.setRequestHeader(_, A);
    }), pe.isUndefined(i.withCredentials) || (m.withCredentials = !!i.withCredentials), o && o !== "json" && (m.responseType = i.responseType), u && ([d, p] = wg(u, !0), m.addEventListener("progress", d)), c && m.upload && ([l, f] = wg(c), m.upload.addEventListener("progress", l), m.upload.addEventListener("loadend", f)), (i.cancelToken || i.signal) && (x = b => {
      m && (n(!b || b.type ? new fl(null, t, m) : b), m.abort(), h(), m = null);
    }, i.cancelToken && i.cancelToken.subscribe(x), i.signal && (i.signal.aborted ? x() : i.signal.addEventListener("abort", x)));
    let y = QP(i.url);
    if (y && !ii.protocols.includes(y)) {
      n(new Xe("Unsupported protocol " + y + ":", Xe.ERR_BAD_REQUEST, t)), h();
      return;
    }
    m.send(s || null);
  });
};
var MEn = (t, e) => {
  if (t = t ? t.filter(Boolean) : [], !e && !t.length) return;
  let r = new AbortController(),
    n = !1,
    i = function (c) {
      if (!n) {
        n = !0, a();
        let u = c instanceof Error ? c : this.reason;
        r.abort(u instanceof Xe ? u : new fl(u instanceof Error ? u.message : u));
      }
    },
    s = e && setTimeout(() => {
      s = null, i(new Xe(`timeout of ${e}ms exceeded`, Xe.ETIMEDOUT));
    }, e),
    a = () => {
      t && (s && clearTimeout(s), s = null, t.forEach(c => {
        c.unsubscribe ? c.unsubscribe(i) : c.removeEventListener("abort", i);
      }), t = null);
    };
  t.forEach(c => {
    if (!n) {
      if (c.aborted) {
        i.call(c);
        return;
      }
      c.addEventListener("abort", i, {
        once: !0
      });
    }
  });
  let {
    signal: o
  } = r;
  return o.unsubscribe = () => pe.asap(a), o;
};
var ETt = MEn;
var LEn = function* (t, e) {
  let r = t.byteLength;
  if (!e || r < e) {
    yield t;
    return;
  }
  let n = 0,
    i;
  for (; n < r;) i = n + e, yield t.slice(n, i), n = i;
};
var UEn = async function* (t, e) {
  for await (let r of $En(t)) yield* LEn(r, e);
};
var $En = async function* (t) {
  if (t[Symbol.asyncIterator]) {
    yield* t;
    return;
  }
  let e = t.getReader();
  try {
    for (;;) {
      let {
        done: r,
        value: n
      } = await e.read();
      if (r) break;
      yield n;
    }
  } finally {
    await e.cancel();
  }
};
var ETe = (t, e, r, n) => {
  let i = UEn(t, e),
    s = 0,
    a,
    o = c => {
      a || (a = !0, n && n(c));
    };
  return new ReadableStream({
    async pull(c) {
      try {
        let {
          done: u,
          value: x
        } = await i.next();
        if (u) {
          o(), c.close();
          return;
        }
        let l = x.byteLength;
        if (r) {
          let d = s += l;
          r(d);
        }
        c.enqueue(new Uint8Array(x));
      } catch (u) {
        throw o(u), u;
      }
    },
    cancel(c) {
      return o(c), i.return();
    }
  }, {
    highWaterMark: 2
  });
};
var vTt = 64 * 1024;
var {
  isFunction: tK
} = pe;
var FEn = t => encodeURIComponent(t).replace(/%([0-9A-F]{2})/gi, (e, r) => String.fromCharCode(parseInt(r, 16)));
var ITt = t => {
  if (!pe.isString(t)) return t;
  try {
    return decodeURIComponent(t);
  } catch {
    return t;
  }
};
var STt = (t, ...e) => {
  try {
    return !!t(...e);
  } catch {
    return !1;
  }
};
var qEn = t => {
  let e = t.indexOf("://"),
    r = t;
  return e !== -1 && (r = r.slice(e + 3)), r.includes("@") || r.includes(":");
};
var jEn = t => {
  let e = pe.global !== void 0 && pe.global !== null ? pe.global : globalThis,
    {
      ReadableStream: r,
      TextEncoder: n
    } = e;
  t = pe.merge.call({
    skipUndefined: !0
  }, {
    Request: e.Request,
    Response: e.Response
  }, t);
  let {
      fetch: i,
      Request: s,
      Response: a
    } = t,
    o = i ? tK(i) : typeof fetch == "function",
    c = tK(s),
    u = tK(a);
  if (!o) return !1;
  let x = o && tK(r),
    l = o && (typeof n == "function" ? (g => y => g.encode(y))(new n()) : async g => new Uint8Array(await new s(g).arrayBuffer())),
    d = c && x && STt(() => {
      let g = !1,
        y = new s(ii.origin, {
          body: new r(),
          method: "POST",
          get duplex() {
            return g = !0, "half";
          }
        }),
        b = y.headers.has("Content-Type");
      return y.body != null && y.body.cancel(), g && !b;
    }),
    f = u && x && STt(() => pe.isReadableStream(new a("").body)),
    p = {
      stream: f && (g => g.body)
    };
  o && ["text", "arrayBuffer", "blob", "formData", "stream"].forEach(g => {
    !p[g] && (p[g] = (y, b) => {
      let A = y && y[g];
      if (A) return A.call(y);
      throw new Xe(`Response type '${g}' is not supported`, Xe.ERR_NOT_SUPPORT, b);
    });
  });
  let h = async g => {
      if (g == null) return 0;
      if (pe.isBlob(g)) return g.size;
      if (pe.isSpecCompliantForm(g)) return (await new s(ii.origin, {
        method: "POST",
        body: g
      }).arrayBuffer()).byteLength;
      if (pe.isArrayBufferView(g) || pe.isArrayBuffer(g)) return g.byteLength;
      if (pe.isURLSearchParams(g) && (g = g + ""), pe.isString(g)) return (await l(g)).byteLength;
    },
    m = async (g, y) => {
      let b = pe.toFiniteNumber(g.getContentLength());
      return b ?? h(y);
    };
  return async g => {
    let {
        url: y,
        method: b,
        data: A,
        signal: _,
        cancelToken: I,
        timeout: w,
        onDownloadProgress: C,
        onUploadProgress: R,
        responseType: D,
        headers: P,
        withCredentials: k = "same-origin",
        fetchOptions: O,
        maxContentLength: $,
        maxBodyLength: q
      } = eK(g),
      G = pe.isNumber($) && $ > -1,
      z = pe.isNumber(q) && q > -1,
      se = Te => pe.hasOwnProp(g, Te) ? g[Te] : void 0,
      re = i || fetch;
    D = D ? (D + "").toLowerCase() : "text";
    let oe = ETt([_, I && I.toAbortSignal()], w),
      he = null,
      Ae = oe && oe.unsubscribe && (() => {
        oe.unsubscribe();
      }),
      ae,
      qe = null,
      ke = () => new Xe("Request body larger than maxBodyLength limit", Xe.ERR_BAD_REQUEST, g, he);
    try {
      let Te,
        ve = se("auth");
      if (ve) {
        let H = pe.getSafeProp(ve, "username") || "",
          Z = pe.getSafeProp(ve, "password") || "";
        Te = {
          username: H,
          password: Z
        };
      }
      if (qEn(y)) {
        let H = new URL(y, ii.origin);
        if (!Te && (H.username || H.password)) {
          let Z = ITt(H.username),
            J = ITt(H.password);
          Te = {
            username: Z,
            password: J
          };
        }
        (H.username || H.password) && (H.username = "", H.password = "", y = H.href);
      }
      if (Te && (P.delete("authorization"), P.set("Authorization", "Basic " + btoa(FEn((Te.username || "") + ":" + (Te.password || ""))))), G && typeof y == "string" && y.startsWith("data:") && mTe(y) > $) throw new Xe("maxContentLength size of " + $ + " exceeded", Xe.ERR_BAD_RESPONSE, g, he);
      if (z && b !== "get" && b !== "head") {
        let H = await h(A);
        if (typeof H == "number" && isFinite(H) && (ae = H, H > q)) throw ke();
      }
      let Ie = z && (pe.isReadableStream(A) || pe.isStream(A)),
        U = (H, Z, J) => ETe(H, vTt, Y => {
          if (z && Y > q) throw qe = ke();
          Z && Z(Y);
        }, J);
      if (d && b !== "get" && b !== "head" && (R || Ie)) {
        if (ae = ae ?? (await m(P, A)), ae !== 0 || Ie) {
          let H = new s(y, {
              method: "POST",
              body: A,
              duplex: "half"
            }),
            Z;
          if (pe.isFormData(A) && (Z = H.headers.get("content-type")) && P.setContentType(Z), H.body) {
            let [J, Y] = R && vS(ae, wg(IS(R))) || [];
            A = U(H.body, J, Y);
          }
        }
      } else if (Ie && !c && x && b !== "get" && b !== "head") A = U(A);else if (Ie && c && !d && b !== "get" && b !== "head") throw new Xe("Stream request bodies are not supported by the current fetch implementation", Xe.ERR_NOT_SUPPORT, g, he);
      pe.isString(k) || (k = k ? "include" : "omit");
      let F = c && "credentials" in s.prototype;
      if (pe.isFormData(A)) {
        let H = P.getContentType();
        H && /^multipart\/form-data/i.test(H) && !/boundary=/i.test(H) && P.delete("content-type");
      }
      P.set("User-Agent", "axios/" + Sg, !1);
      let j = {
        ...O,
        signal: oe,
        method: b.toUpperCase(),
        headers: lS(P.normalize()),
        body: A,
        duplex: "half",
        credentials: F ? k : void 0
      };
      he = c && new s(y, j);
      let W = await (c ? re(he, O) : re(y, j)),
        X = ms.from(W.headers);
      if (G) {
        let H = pe.toFiniteNumber(X.getContentLength());
        if (H != null && H > $) throw new Xe("maxContentLength size of " + $ + " exceeded", Xe.ERR_BAD_RESPONSE, g, he);
      }
      let ee = f && (D === "stream" || D === "response");
      if (f && W.body && (C || G || ee && Ae)) {
        let H = {};
        ["status", "statusText", "headers"].forEach(de => {
          H[de] = W[de];
        });
        let Z = pe.toFiniteNumber(X.getContentLength()),
          [J, Y] = C && vS(Z, wg(IS(C), !0)) || [],
          ue = 0,
          _e = de => {
            if (G && (ue = de, ue > $)) throw new Xe("maxContentLength size of " + $ + " exceeded", Xe.ERR_BAD_RESPONSE, g, he);
            J && J(de);
          };
        W = new a(ETe(W.body, vTt, _e, () => {
          Y && Y(), Ae && Ae();
        }), H);
      }
      D = D || "text";
      let ie = await p[pe.findKey(p, D) || "text"](W, g);
      if (G && !f && !ee) {
        let H;
        if (ie != null && (typeof ie.byteLength == "number" ? H = ie.byteLength : typeof ie.size == "number" ? H = ie.size : typeof ie == "string" && (H = typeof n == "function" ? new n().encode(ie).byteLength : ie.length)), typeof H == "number" && H > $) throw new Xe("maxContentLength size of " + $ + " exceeded", Xe.ERR_BAD_RESPONSE, g, he);
      }
      return !ee && Ae && Ae(), await new Promise((H, Z) => {
        Yh(H, Z, {
          data: ie,
          headers: ms.from(W.headers),
          status: W.status,
          statusText: W.statusText,
          config: g,
          request: he
        });
      });
    } catch (Te) {
      if (Ae && Ae(), oe && oe.aborted && oe.reason instanceof Xe) {
        let ve = oe.reason;
        throw ve.config = g, he && (ve.request = he), Te !== ve && Object.defineProperty(ve, "cause", {
          __proto__: null,
          value: Te,
          writable: !0,
          enumerable: !1,
          configurable: !0
        }), ve;
      }
      if (qe) throw he && !qe.request && (qe.request = he), qe;
      if (Te instanceof Xe) throw he && !Te.request && (Te.request = he), Te;
      if (Te && Te.name === "TypeError" && /Load failed|fetch/i.test(Te.message)) {
        let ve = new Xe("Network Error", Xe.ERR_NETWORK, g, he, Te && Te.response);
        throw Object.defineProperty(ve, "cause", {
          __proto__: null,
          value: Te.cause || Te,
          writable: !0,
          enumerable: !1,
          configurable: !0
        }), ve;
      }
      throw Xe.from(Te, Te && Te.code, g, he, Te && Te.response);
    }
  };
};
var HEn = new Map();
var vTe = t => {
  let e = t && t.env || {},
    {
      fetch: r,
      Request: n,
      Response: i
    } = e,
    s = [n, i, r],
    a = s.length,
    o = a,
    c,
    u,
    x = HEn;
  for (; o--;) c = s[o], u = x.get(c), u === void 0 && x.set(c, u = o ? new Map() : jEn(e)), x = u;
  return u;
};
var ITe = {
  http: gTt,
  xhr: _Tt,
  fetch: {
    get: vTe
  }
};
pe.forEach(ITe, (t, e) => {
  if (t) {
    try {
      Object.defineProperty(t, "name", {
        __proto__: null,
        value: e
      });
    } catch {}
    Object.defineProperty(t, "adapterName", {
      __proto__: null,
      value: e
    });
  }
});
var wTt = t => `- ${t}`;
var GEn = t => pe.isFunction(t) || t === null || t === !1;
function QEn(t, e) {
  t = pe.isArray(t) ? t : [t];
  let {
      length: r
    } = t,
    n,
    i,
    s = {};
  for (let a = 0; a < r; a++) {
    n = t[a];
    let o;
    if (i = n, !GEn(n) && (i = ITe[(o = String(n)).toLowerCase()], i === void 0)) throw new Xe(`Unknown adapter '${o}'`);
    if (i && (pe.isFunction(i) || (i = i.get(e)))) break;
    s[o || "#" + a] = i;
  }
  if (!i) {
    let a = Object.entries(s).map(([c, u]) => `adapter ${c} ` + (u === !1 ? "is not supported by the environment" : "is not available in the build")),
      o = r ? a.length > 1 ? `since :
` + a.map(wTt).join(`
`) : " " + wTt(a[0]) : "as no adapter specified";
    throw new Xe("There is no suitable adapter to dispatch the request " + o, Xe.ERR_NOT_SUPPORT);
  }
  return i;
}
var rK = {
  getAdapter: QEn,
  adapters: ITe
};
function STe(t) {
  if (t.cancelToken && t.cancelToken.throwIfRequested(), t.signal && t.signal.aborted) throw new fl(null, t);
}
function KP(t) {
  return STe(t), t.headers = ms.from(t.headers), t.data = BP.call(t, t.transformRequest), ["post", "put", "patch"].indexOf(t.method) !== -1 && t.headers.setContentType("application/x-www-form-urlencoded", !1), rK.getAdapter(t.adapter || yS.adapter, t)(t).then(function (n) {
    STe(t), t.response = n;
    try {
      n.data = BP.call(t, t.transformResponse, n);
    } finally {
      delete t.response;
    }
    return n.headers = ms.from(n.headers), n;
  }, function (n) {
    if (!MP(n) && (STe(t), n && n.response)) {
      t.response = n.response;
      try {
        n.response.data = BP.call(t, t.transformResponse, n.response);
      } finally {
        delete t.response;
      }
      n.response.headers = ms.from(n.response.headers);
    }
    return Promise.reject(n);
  });
}
var nK = {};
["object", "boolean", "number", "function", "string", "symbol"].forEach((t, e) => {
  nK[t] = function (n) {
    return typeof n === t || "a" + (e < 1 ? "n " : " ") + t;
  };
});
var CTt = {};
nK.transitional = function (e, r, n) {
  function i(s, a) {
    return "[Axios v" + Sg + "] Transitional option '" + s + "'" + a + (n ? ". " + n : "");
  }
  return (s, a, o) => {
    if (e === !1) throw new Xe(i(a, " has been removed" + (r ? " in " + r : "")), Xe.ERR_DEPRECATED);
    return r && !CTt[a] && (CTt[a] = !0, console.warn(i(a, " has been deprecated since v" + r + " and will be removed in the near future"))), e ? e(s, a, o) : !0;
  };
};
nK.spelling = function (e) {
  return (r, n) => (console.warn(`${n} is likely a misspelling of ${e}`), !0);
};
function zEn(t, e, r) {
  if (typeof t != "object" || t === null) throw new Xe("options must be an object", Xe.ERR_BAD_OPTION_VALUE);
  let n = Object.keys(t),
    i = n.length;
  for (; i-- > 0;) {
    let s = n[i],
      a = Object.prototype.hasOwnProperty.call(e, s) ? e[s] : void 0;
    if (a) {
      let o = t[s],
        c = o === void 0 || a(o, s, t);
      if (c !== !0) throw new Xe("option " + s + " must be " + c, Xe.ERR_BAD_OPTION_VALUE);
      continue;
    }
    if (r !== !0) throw new Xe("Unknown option " + s, Xe.ERR_BAD_OPTION);
  }
}
var WP = {
  assertOptions: zEn,
  validators: nK
};
var yc = WP.validators;
var SS = class {
  constructor(e) {
    this.defaults = e || {}, this.interceptors = {
      request: new T9e(),
      response: new T9e()
    };
  }
  async request(e, r) {
    try {
      return await this._request(e, r);
    } catch (n) {
      if (n instanceof Error) {
        let i = {};
        Error.captureStackTrace ? Error.captureStackTrace(i) : i = new Error();
        let s = (() => {
          if (!i.stack) return "";
          let a = i.stack.indexOf(`
`);
          return a === -1 ? "" : i.stack.slice(a + 1);
        })();
        try {
          if (!n.stack) n.stack = s;else if (s) {
            let a = s.indexOf(`
`),
              o = a === -1 ? -1 : s.indexOf(`
`, a + 1),
              c = o === -1 ? "" : s.slice(o + 1);
            String(n.stack).endsWith(c) || (n.stack += `
` + s);
          }
        } catch {}
      }
      throw n;
    }
  }
  _request(e, r) {
    typeof e == "string" ? (r = r || {}, r.url = e) : r = e || {}, r = yp(this.defaults, r);
    let {
      transitional: n,
      paramsSerializer: i,
      headers: s
    } = r;
    n !== void 0 && WP.assertOptions(n, {
      silentJSONParsing: yc.transitional(yc.boolean),
      forcedJSONParsing: yc.transitional(yc.boolean),
      clarifyTimeoutError: yc.transitional(yc.boolean),
      legacyInterceptorReqResOrdering: yc.transitional(yc.boolean),
      advertiseZstdAcceptEncoding: yc.transitional(yc.boolean),
      validateStatusUndefinedResolves: yc.transitional(yc.boolean)
    }, !1), i != null && (pe.isFunction(i) ? r.paramsSerializer = {
      serialize: i
    } : WP.assertOptions(i, {
      encode: yc.function,
      serialize: yc.function
    }, !0)), r.allowAbsoluteUrls !== void 0 || (this.defaults.allowAbsoluteUrls !== void 0 ? r.allowAbsoluteUrls = this.defaults.allowAbsoluteUrls : r.allowAbsoluteUrls = !0), WP.assertOptions(r, {
      baseUrl: yc.spelling("baseURL"),
      withXsrfToken: yc.spelling("withXSRFToken")
    }, !0), r.method = (r.method || this.defaults.method || "get").toLowerCase();
    let a = s && pe.merge(s.common, s[r.method]);
    s && pe.forEach(["delete", "get", "head", "post", "put", "patch", "query", "common"], p => {
      delete s[p];
    }), r.headers = ms.concat(a, s);
    let o = [],
      c = !0;
    this.interceptors.request.forEach(function (h) {
      if (typeof h.runWhen == "function" && h.runWhen(r) === !1) return;
      c = c && h.synchronous;
      let m = r.transitional || t7;
      m && m.legacyInterceptorReqResOrdering ? o.unshift(h.fulfilled, h.rejected) : o.push(h.fulfilled, h.rejected);
    });
    let u = [];
    this.interceptors.response.forEach(function (h) {
      u.push(h.fulfilled, h.rejected);
    });
    let x,
      l = 0,
      d;
    if (!c) {
      let p = [KP.bind(this), void 0];
      for (p.unshift(...o), p.push(...u), d = p.length, x = Promise.resolve(r); l < d;) x = x.then(p[l++], p[l++]);
      return x;
    }
    d = o.length;
    let f = r;
    for (; l < d;) {
      let p = o[l++],
        h = o[l++];
      try {
        f = p ? p(f) : f;
      } catch (m) {
        if (!h) {
          x = Promise.reject(m);
          break;
        }
        try {
          let g = h.call(this, m);
          pe.isThenable(g) && (x = Promise.resolve(g).then(() => KP.call(this, f)));
        } catch (g) {
          x = Promise.reject(g);
        }
        break;
      }
    }
    if (!x) try {
      x = KP.call(this, f);
    } catch (p) {
      x = Promise.reject(p);
    }
    for (l = 0, d = u.length; l < d;) x = x.then(u[l++], u[l++]);
    return x;
  }
  getUri(e) {
    e = yp(this.defaults, e);
    let r = o3(e.baseURL, e.url, e.allowAbsoluteUrls, e);
    return a3(r, e.params, e.paramsSerializer);
  }
};
pe.forEach(["delete", "get", "head", "options"], function (e) {
  SS.prototype[e] = function (r, n) {
    return this.request(yp(n || {}, {
      method: e,
      url: r,
      data: n && pe.hasOwnProp(n, "data") ? n.data : void 0
    }));
  };
});
pe.forEach(["post", "put", "patch", "query"], function (e) {
  function r(n) {
    return function (s, a, o) {
      return this.request(yp(o || {}, {
        method: e,
        headers: n ? {
          "Content-Type": "multipart/form-data"
        } : {},
        url: s,
        data: a
      }));
    };
  }
  SS.prototype[e] = r(), e !== "query" && (SS.prototype[e + "Form"] = r(!0));
});
var JP = SS;
var wTe = class t {
  constructor(e) {
    if (typeof e != "function") throw new TypeError("executor must be a function.");
    let r;
    this.promise = new Promise(function (s) {
      r = s;
    });
    let n = this;
    this.promise.then(i => {
      if (!n._listeners) return;
      let s = n._listeners.length;
      for (; s-- > 0;) n._listeners[s](i);
      n._listeners = null;
    }), this.promise.then = i => {
      let s,
        a = new Promise(o => {
          n.subscribe(o), s = o;
        }).then(i);
      return a.cancel = function () {
        n.unsubscribe(s);
      }, a;
    }, e(function (s, a, o) {
      n.reason || (n.reason = new fl(s, a, o), r(n.reason));
    });
  }
  throwIfRequested() {
    if (this.reason) throw this.reason;
  }
  subscribe(e) {
    if (this.reason) {
      e(this.reason);
      return;
    }
    this._listeners ? this._listeners.push(e) : this._listeners = [e];
  }
  unsubscribe(e) {
    if (!this._listeners) return;
    let r = this._listeners.indexOf(e);
    r !== -1 && this._listeners.splice(r, 1);
  }
  toAbortSignal() {
    let e = new AbortController(),
      r = n => {
        e.abort(n);
      };
    return this.subscribe(r), e.signal.unsubscribe = () => this.unsubscribe(r), e.signal;
  }
  static source() {
    let e;
    return {
      token: new t(function (i) {
        e = i;
      }),
      cancel: e
    };
  }
};
var TTt = wTe;
function CTe(t) {
  return function (r) {
    return t.apply(null, r);
  };
}
function TTe(t) {
  return pe.isObject(t) && t.isAxiosError === !0;
}
var RTe = {
  Continue: 100,
  SwitchingProtocols: 101,
  Processing: 102,
  EarlyHints: 103,
  Ok: 200,
  Created: 201,
  Accepted: 202,
  NonAuthoritativeInformation: 203,
  NoContent: 204,
  ResetContent: 205,
  PartialContent: 206,
  MultiStatus: 207,
  AlreadyReported: 208,
  ImUsed: 226,
  MultipleChoices: 300,
  MovedPermanently: 301,
  Found: 302,
  SeeOther: 303,
  NotModified: 304,
  UseProxy: 305,
  Unused: 306,
  TemporaryRedirect: 307,
  PermanentRedirect: 308,
  BadRequest: 400,
  Unauthorized: 401,
  PaymentRequired: 402,
  Forbidden: 403,
  NotFound: 404,
  MethodNotAllowed: 405,
  NotAcceptable: 406,
  ProxyAuthenticationRequired: 407,
  RequestTimeout: 408,
  Conflict: 409,
  Gone: 410,
  LengthRequired: 411,
  PreconditionFailed: 412,
  PayloadTooLarge: 413,
  UriTooLong: 414,
  UnsupportedMediaType: 415,
  RangeNotSatisfiable: 416,
  ExpectationFailed: 417,
  ImATeapot: 418,
  MisdirectedRequest: 421,
  UnprocessableEntity: 422,
  Locked: 423,
  FailedDependency: 424,
  TooEarly: 425,
  UpgradeRequired: 426,
  PreconditionRequired: 428,
  TooManyRequests: 429,
  RequestHeaderFieldsTooLarge: 431,
  UnavailableForLegalReasons: 451,
  InternalServerError: 500,
  NotImplemented: 501,
  BadGateway: 502,
  ServiceUnavailable: 503,
  GatewayTimeout: 504,
  HttpVersionNotSupported: 505,
  VariantAlsoNegotiates: 506,
  InsufficientStorage: 507,
  LoopDetected: 508,
  NotExtended: 510,
  NetworkAuthenticationRequired: 511,
  WebServerReturnsAnUnknownError: 520,
  WebServerIsDown: 521,
  ConnectionTimedOut: 522,
  OriginIsUnreachable: 523,
  TimeoutOccurred: 524,
  SslHandshakeFailed: 525,
  InvalidSslCertificate: 526
};
Object.entries(RTe).forEach(([t, e]) => {
  RTe[e] = t;
});
var RTt = RTe;
function NTt(t) {
  let e = new JP(t),
    r = IP(JP.prototype.request, e);
  return pe.extend(r, JP.prototype, e, {
    allOwnKeys: !0
  }), pe.extend(r, e, null, {
    allOwnKeys: !0
  }), r.create = function (i) {
    return NTt(yp(t, i));
  }, r;
}
var Wa = NTt(yS);
Wa.Axios = JP;
Wa.CanceledError = fl;
Wa.CancelToken = TTt;
Wa.isCancel = MP;
Wa.VERSION = Sg;
Wa.toFormData = e7;
Wa.AxiosError = Xe;
Wa.Cancel = Wa.CanceledError;
Wa.all = function (e) {
  return Promise.all(e);
};
Wa.spread = CTe;
Wa.isAxiosError = TTe;
Wa.mergeConfig = yp;
Wa.AxiosHeaders = ms;
Wa.formToJSON = t => QY(pe.isHTMLForm(t) ? new FormData(t) : t);
Wa.getAdapter = rK.getAdapter;
Wa.HttpStatusCode = RTt;
Wa.default = Wa;
var Me = Wa;
var {
  Axios: Jts,
  AxiosError: Xts,
  CanceledError: Zts,
  isCancel: ers,
  CancelToken: trs,
  VERSION: rrs,
  all: nrs,
  Cancel: irs,
  isAxiosError: srs,
  spread: ars,
  toFormData: ors,
  AxiosHeaders: crs,
  HttpStatusCode: urs,
  formToJSON: xrs,
  getAdapter: lrs,
  mergeConfig: drs,
  create: frs
} = Me;
var pW = {};
ui(pW, {
  contains: () => ZCn,
  default: () => XCn,
  html: () => oRe,
  load: () => lt,
  merge: () => e8n,
  parseHTML: () => t8n,
  root: () => r8n,
  text: () => kg,
  xml: () => cRe
});
var Mvn = {
  xml: !1,
  decodeEntities: !0
};
var sO = Mvn;
var BRt = {
  _useHtmlParser2: !0,
  xmlMode: !0
};
function aO(t) {
  return t?.xml ? typeof t.xml == "boolean" ? BRt : {
    ...BRt,
    ...t.xml
  } : t ?? void 0;
}
var o7 = {};
ui(o7, {
  contains: () => uRe,
  html: () => oRe,
  merge: () => CIn,
  parseHTML: () => SIn,
  root: () => wIn,
  text: () => kg,
  xml: () => cRe
});
var a7 = {};
ui(a7, {
  DocumentPosition: () => Gd,
  append: () => oIn,
  appendChild: () => aIn,
  compareDocumentPosition: () => uNt,
  existsOne: () => oNt,
  filter: () => MS,
  find: () => TK,
  findAll: () => lIn,
  findOne: () => RK,
  findOneChild: () => xIn,
  getAttributeValue: () => rIn,
  getChildren: () => BS,
  getElementById: () => hIn,
  getElements: () => pIn,
  getElementsByClassName: () => mIn,
  getElementsByTagName: () => v3,
  getElementsByTagType: () => gIn,
  getFeed: () => aRe,
  getInnerHTML: () => tIn,
  getName: () => iIn,
  getOuterHTML: () => sNt,
  getParent: () => aNt,
  getSiblings: () => iRe,
  getText: () => SK,
  hasAttrib: () => nIn,
  hasChildren: () => Ki,
  innerText: () => fO,
  isCDATA: () => PS,
  isComment: () => E3,
  isDocument: () => _p,
  isTag: () => jt,
  isText: () => hx,
  nextElementSibling: () => wK,
  prepend: () => uIn,
  prependChild: () => cIn,
  prevElementSibling: () => CK,
  removeElement: () => Og,
  removeSubsets: () => yIn,
  replaceElement: () => sIn,
  testElement: () => fIn,
  textContent: () => Pg,
  uniqueSort: () => i7
});
var Zn;
(function (t) {
  t.Root = "root", t.Text = "text", t.Directive = "directive", t.Comment = "comment", t.Script = "script", t.Style = "style", t.Tag = "tag", t.CDATA = "cdata", t.Doctype = "doctype";
})(Zn || (Zn = {}));
function MRt(t) {
  return t.type === Zn.Tag || t.type === Zn.Script || t.type === Zn.Style;
}
var LRt = Zn.Root;
var URt = Zn.Text;
var $Rt = Zn.Directive;
var FRt = Zn.Comment;
var qRt = Zn.Script;
var jRt = Zn.Style;
var HRt = Zn.Tag;
var VRt = Zn.CDATA;
var GRt = Zn.Doctype;
var mK = class {
  constructor() {
    this.parent = null, this.prev = null, this.next = null, this.startIndex = null, this.endIndex = null;
  }
  get parentNode() {
    return this.parent;
  }
  set parentNode(e) {
    this.parent = e;
  }
  get previousSibling() {
    return this.prev;
  }
  set previousSibling(e) {
    this.prev = e;
  }
  get nextSibling() {
    return this.next;
  }
  set nextSibling(e) {
    this.next = e;
  }
  cloneNode(e = !1) {
    return xO(this, e);
  }
};
var oO = class extends mK {
  constructor(e) {
    super(), this.data = e;
  }
  get nodeValue() {
    return this.data;
  }
  set nodeValue(e) {
    this.data = e;
  }
};
var Zh = class extends oO {
  constructor() {
    super(...arguments), this.type = Zn.Text;
  }
  get nodeType() {
    return 3;
  }
};
var b3 = class extends oO {
  constructor() {
    super(...arguments), this.type = Zn.Comment;
  }
  get nodeType() {
    return 8;
  }
};
var A3 = class extends oO {
  constructor(e, r) {
    super(r), this.name = e, this.type = Zn.Directive;
  }
  get nodeType() {
    return 1;
  }
};
var cO = class extends mK {
  constructor(e) {
    super(), this.children = e;
  }
  get firstChild() {
    var e;
    return (e = this.children[0]) !== null && e !== void 0 ? e : null;
  }
  get lastChild() {
    return this.children.length > 0 ? this.children[this.children.length - 1] : null;
  }
  get childNodes() {
    return this.children;
  }
  set childNodes(e) {
    this.children = e;
  }
};
var uO = class extends cO {
  constructor() {
    super(...arguments), this.type = Zn.CDATA;
  }
  get nodeType() {
    return 4;
  }
};
var hl = class extends cO {
  constructor() {
    super(...arguments), this.type = Zn.Root;
  }
  get nodeType() {
    return 9;
  }
};
var _3 = class extends cO {
  constructor(e, r, n = [], i = e === "script" ? Zn.Script : e === "style" ? Zn.Style : Zn.Tag) {
    super(n), this.name = e, this.attribs = r, this.type = i;
  }
  get nodeType() {
    return 1;
  }
  get tagName() {
    return this.name;
  }
  set tagName(e) {
    this.name = e;
  }
  get attributes() {
    return Object.keys(this.attribs).map(e => {
      var r, n;
      return {
        name: e,
        value: this.attribs[e],
        namespace: (r = this["x-attribsNamespace"]) === null || r === void 0 ? void 0 : r[e],
        prefix: (n = this["x-attribsPrefix"]) === null || n === void 0 ? void 0 : n[e]
      };
    });
  }
};
function jt(t) {
  return MRt(t);
}
function PS(t) {
  return t.type === Zn.CDATA;
}
function hx(t) {
  return t.type === Zn.Text;
}
function E3(t) {
  return t.type === Zn.Comment;
}
function gK(t) {
  return t.type === Zn.Directive;
}
function _p(t) {
  return t.type === Zn.Root;
}
function Ki(t) {
  return Object.prototype.hasOwnProperty.call(t, "children");
}
function xO(t, e = !1) {
  let r;
  if (hx(t)) r = new Zh(t.data);else if (E3(t)) r = new b3(t.data);else if (jt(t)) {
    let n = e ? KTe(t.children) : [],
      i = new _3(t.name, {
        ...t.attribs
      }, n);
    n.forEach(s => s.parent = i), t.namespace != null && (i.namespace = t.namespace), t["x-attribsNamespace"] && (i["x-attribsNamespace"] = {
      ...t["x-attribsNamespace"]
    }), t["x-attribsPrefix"] && (i["x-attribsPrefix"] = {
      ...t["x-attribsPrefix"]
    }), r = i;
  } else if (PS(t)) {
    let n = e ? KTe(t.children) : [],
      i = new uO(n);
    n.forEach(s => s.parent = i), r = i;
  } else if (_p(t)) {
    let n = e ? KTe(t.children) : [],
      i = new hl(n);
    n.forEach(s => s.parent = i), t["x-mode"] && (i["x-mode"] = t["x-mode"]), r = i;
  } else if (gK(t)) {
    let n = new A3(t.name, t.data);
    t["x-name"] != null && (n["x-name"] = t["x-name"], n["x-publicId"] = t["x-publicId"], n["x-systemId"] = t["x-systemId"]), r = n;
  } else throw new Error(`Not implemented yet: ${t.type}`);
  return r.startIndex = t.startIndex, r.endIndex = t.endIndex, t.sourceCodeLocation != null && (r.sourceCodeLocation = t.sourceCodeLocation), r;
}
function KTe(t) {
  let e = t.map(r => xO(r, !0));
  for (let r = 1; r < e.length; r++) e[r].prev = e[r - 1], e[r - 1].next = e[r];
  return e;
}
var zRt = {
  withStartIndices: !1,
  withEndIndices: !1,
  xmlMode: !1
};
var OS = class {
  constructor(e, r, n) {
    this.dom = [], this.root = new hl(this.dom), this.done = !1, this.tagStack = [this.root], this.lastNode = null, this.parser = null, typeof r == "function" && (n = r, r = zRt), typeof e == "object" && (r = e, e = void 0), this.callback = e ?? null, this.options = r ?? zRt, this.elementCB = n ?? null;
  }
  onparserinit(e) {
    this.parser = e;
  }
  onreset() {
    this.dom = [], this.root = new hl(this.dom), this.done = !1, this.tagStack = [this.root], this.lastNode = null, this.parser = null;
  }
  onend() {
    this.done || (this.done = !0, this.parser = null, this.handleCallback(null));
  }
  onerror(e) {
    this.handleCallback(e);
  }
  onclosetag() {
    this.lastNode = null;
    let e = this.tagStack.pop();
    this.options.withEndIndices && (e.endIndex = this.parser.endIndex), this.elementCB && this.elementCB(e);
  }
  onopentag(e, r) {
    let n = this.options.xmlMode ? Zn.Tag : void 0,
      i = new _3(e, r, void 0, n);
    this.addNode(i), this.tagStack.push(i);
  }
  ontext(e) {
    let {
      lastNode: r
    } = this;
    if (r && r.type === Zn.Text) r.data += e, this.options.withEndIndices && (r.endIndex = this.parser.endIndex);else {
      let n = new Zh(e);
      this.addNode(n), this.lastNode = n;
    }
  }
  oncomment(e) {
    if (this.lastNode && this.lastNode.type === Zn.Comment) {
      this.lastNode.data += e;
      return;
    }
    let r = new b3(e);
    this.addNode(r), this.lastNode = r;
  }
  oncommentend() {
    this.lastNode = null;
  }
  oncdatastart() {
    let e = new Zh(""),
      r = new uO([e]);
    this.addNode(r), e.parent = r, this.lastNode = e;
  }
  oncdataend() {
    this.lastNode = null;
  }
  onprocessinginstruction(e, r) {
    let n = new A3(e, r);
    this.addNode(n);
  }
  handleCallback(e) {
    if (typeof this.callback == "function") this.callback(e, this.dom);else if (e) throw e;
  }
  addNode(e) {
    let r = this.tagStack[this.tagStack.length - 1],
      n = r.children[r.children.length - 1];
    this.options.withStartIndices && (e.startIndex = this.parser.startIndex), this.options.withEndIndices && (e.endIndex = this.parser.endIndex), r.children.push(e), n && (e.prev = n, n.next = e), e.parent = r, this.lastNode = null;
  }
};
var yK = new Uint16Array("ᵁ<Õıʊҝջאٵ۞ޢߖࠏ੊ઑඡ๭༉༦჊ረዡᐕᒝᓃᓟᔥ\0\0\0\0\0\0ᕫᛍᦍᰒᷝ὾⁠↰⊍⏀⏻⑂⠤⤒ⴈ⹈⿎〖㊺㘹㞬㣾㨨㩱㫠㬮ࠀEMabcfglmnoprstu\\bfms¦³¹ÈÏlig耻Æ䃆P耻&䀦cute耻Á䃁reve;䄂Āiyx}rc耻Â䃂;䐐r;쀀𝔄rave耻À䃀pha;䎑acr;䄀d;橓Āgp¡on;䄄f;쀀𝔸plyFunction;恡ing耻Å䃅Ācs¾Ãr;쀀𝒜ign;扔ilde耻Ã䃃ml耻Ä䃄ЀaceforsuåûþėĜĢħĪĀcrêòkslash;或Ŷöø;櫧ed;挆y;䐑ƀcrtąċĔause;戵noullis;愬a;䎒r;쀀𝔅pf;쀀𝔹eve;䋘còēmpeq;扎܀HOacdefhilorsuōőŖƀƞƢƵƷƺǜȕɳɸɾcy;䐧PY耻©䂩ƀcpyŝŢźute;䄆Ā;iŧŨ拒talDifferentialD;慅leys;愭ȀaeioƉƎƔƘron;䄌dil耻Ç䃇rc;䄈nint;戰ot;䄊ĀdnƧƭilla;䂸terDot;䂷òſi;䎧rcleȀDMPTǇǋǑǖot;抙inus;抖lus;投imes;抗oĀcsǢǸkwiseContourIntegral;戲eCurlyĀDQȃȏoubleQuote;思uote;怙ȀlnpuȞȨɇɕonĀ;eȥȦ户;橴ƀgitȯȶȺruent;扡nt;戯ourIntegral;戮ĀfrɌɎ;愂oduct;成nterClockwiseContourIntegral;戳oss;樯cr;쀀𝒞pĀ;Cʄʅ拓ap;才րDJSZacefiosʠʬʰʴʸˋ˗ˡ˦̳ҍĀ;oŹʥtrahd;椑cy;䐂cy;䐅cy;䐏ƀgrsʿ˄ˇger;怡r;憡hv;櫤Āayː˕ron;䄎;䐔lĀ;t˝˞戇a;䎔r;쀀𝔇Āaf˫̧Ācm˰̢riticalȀADGT̖̜̀̆cute;䂴oŴ̋̍;䋙bleAcute;䋝rave;䁠ilde;䋜ond;拄ferentialD;慆Ѱ̽\0\0\0͔͂\0Ѕf;쀀𝔻ƀ;DE͈͉͍䂨ot;惜qual;扐blèCDLRUVͣͲ΂ϏϢϸontourIntegraìȹoɴ͹\0\0ͻ»͉nArrow;懓Āeo·ΤftƀARTΐΖΡrrow;懐ightArrow;懔eåˊngĀLRΫτeftĀARγιrrow;柸ightArrow;柺ightArrow;柹ightĀATϘϞrrow;懒ee;抨pɁϩ\0\0ϯrrow;懑ownArrow;懕erticalBar;戥ǹABLRTaВЪаўѿͼrrowƀ;BUНОТ憓ar;椓pArrow;懵reve;䌑eft˒к\0ц\0ѐightVector;楐eeVector;楞ectorĀ;Bљњ憽ar;楖ightǔѧ\0ѱeeVector;楟ectorĀ;BѺѻ懁ar;楗eeĀ;A҆҇护rrow;憧ĀctҒҗr;쀀𝒟rok;䄐ࠀNTacdfglmopqstuxҽӀӄӋӞӢӧӮӵԡԯԶՒ՝ՠեG;䅊H耻Ð䃐cute耻É䃉ƀaiyӒӗӜron;䄚rc耻Ê䃊;䐭ot;䄖r;쀀𝔈rave耻È䃈ement;戈ĀapӺӾcr;䄒tyɓԆ\0\0ԒmallSquare;旻erySmallSquare;斫ĀgpԦԪon;䄘f;쀀𝔼silon;䎕uĀaiԼՉlĀ;TՂՃ橵ilde;扂librium;懌Āci՗՚r;愰m;橳a;䎗ml耻Ë䃋Āipժկsts;戃onentialE;慇ʀcfiosօֈ֍ֲ׌y;䐤r;쀀𝔉lledɓ֗\0\0֣mallSquare;旼erySmallSquare;斪Ͱֺ\0ֿ\0\0ׄf;쀀𝔽All;戀riertrf;愱cò׋؀JTabcdfgorstר׬ׯ׺؀ؒؖ؛؝أ٬ٲcy;䐃耻>䀾mmaĀ;d׷׸䎓;䏜reve;䄞ƀeiy؇،ؐdil;䄢rc;䄜;䐓ot;䄠r;쀀𝔊;拙pf;쀀𝔾eater̀EFGLSTصلَٖٛ٦qualĀ;Lؾؿ扥ess;招ullEqual;执reater;檢ess;扷lantEqual;橾ilde;扳cr;쀀𝒢;扫ЀAacfiosuڅڋږڛڞڪھۊRDcy;䐪Āctڐڔek;䋇;䁞irc;䄤r;愌lbertSpace;愋ǰگ\0ڲf;愍izontalLine;攀Āctۃۅòکrok;䄦mpńېۘownHumðįqual;扏܀EJOacdfgmnostuۺ۾܃܇܎ܚܞܡܨ݄ݸދޏޕcy;䐕lig;䄲cy;䐁cute耻Í䃍Āiyܓܘrc耻Î䃎;䐘ot;䄰r;愑rave耻Ì䃌ƀ;apܠܯܿĀcgܴܷr;䄪inaryI;慈lieóϝǴ݉\0ݢĀ;eݍݎ戬Āgrݓݘral;戫section;拂isibleĀCTݬݲomma;恣imes;恢ƀgptݿރވon;䄮f;쀀𝕀a;䎙cr;愐ilde;䄨ǫޚ\0ޞcy;䐆l耻Ï䃏ʀcfosuެ޷޼߂ߐĀiyޱ޵rc;䄴;䐙r;쀀𝔍pf;쀀𝕁ǣ߇\0ߌr;쀀𝒥rcy;䐈kcy;䐄΀HJacfosߤߨ߽߬߱ࠂࠈcy;䐥cy;䐌ppa;䎚Āey߶߻dil;䄶;䐚r;쀀𝔎pf;쀀𝕂cr;쀀𝒦րJTaceflmostࠥࠩࠬࡐࡣ঳সে্਷ੇcy;䐉耻<䀼ʀcmnpr࠷࠼ࡁࡄࡍute;䄹bda;䎛g;柪lacetrf;愒r;憞ƀaeyࡗ࡜ࡡron;䄽dil;䄻;䐛Āfsࡨ॰tԀACDFRTUVarࡾࢩࢱࣦ࣠ࣼयज़ΐ४Ānrࢃ࢏gleBracket;柨rowƀ;BR࢙࢚࢞憐ar;懤ightArrow;懆eiling;挈oǵࢷ\0ࣃbleBracket;柦nǔࣈ\0࣒eeVector;楡ectorĀ;Bࣛࣜ懃ar;楙loor;挊ightĀAV࣯ࣵrrow;憔ector;楎Āerँगeƀ;AVउऊऐ抣rrow;憤ector;楚iangleƀ;BEतथऩ抲ar;槏qual;抴pƀDTVषूौownVector;楑eeVector;楠ectorĀ;Bॖॗ憿ar;楘ectorĀ;B॥०憼ar;楒ightáΜs̀EFGLSTॾঋকঝঢভqualGreater;拚ullEqual;扦reater;扶ess;檡lantEqual;橽ilde;扲r;쀀𝔏Ā;eঽা拘ftarrow;懚idot;䄿ƀnpw৔ਖਛgȀLRlr৞৷ਂਐeftĀAR০৬rrow;柵ightArrow;柷ightArrow;柶eftĀarγਊightáοightáϊf;쀀𝕃erĀLRਢਬeftArrow;憙ightArrow;憘ƀchtਾੀੂòࡌ;憰rok;䅁;扪Ѐacefiosuਗ਼੝੠੷੼અઋ઎p;椅y;䐜Ādl੥੯iumSpace;恟lintrf;愳r;쀀𝔐nusPlus;戓pf;쀀𝕄cò੶;䎜ҀJacefostuણધભીଔଙඑ඗ඞcy;䐊cute;䅃ƀaey઴હાron;䅇dil;䅅;䐝ƀgswે૰଎ativeƀMTV૓૟૨ediumSpace;怋hiĀcn૦૘ë૙eryThiî૙tedĀGL૸ଆreaterGreateòٳessLesóੈLine;䀊r;쀀𝔑ȀBnptଢନଷ଺reak;恠BreakingSpace;䂠f;愕ڀ;CDEGHLNPRSTV୕ୖ୪୼஡௫ఄ౞಄ದ೘ൡඅ櫬Āou୛୤ngruent;扢pCap;扭oubleVerticalBar;戦ƀlqxஃஊ஛ement;戉ualĀ;Tஒஓ扠ilde;쀀≂̸ists;戄reater΀;EFGLSTஶஷ஽௉௓௘௥扯qual;扱ullEqual;쀀≧̸reater;쀀≫̸ess;批lantEqual;쀀⩾̸ilde;扵umpń௲௽ownHump;쀀≎̸qual;쀀≏̸eĀfsఊధtTriangleƀ;BEచఛడ拪ar;쀀⧏̸qual;括s̀;EGLSTవశ఼ౄోౘ扮qual;扰reater;扸ess;쀀≪̸lantEqual;쀀⩽̸ilde;扴estedĀGL౨౹reaterGreater;쀀⪢̸essLess;쀀⪡̸recedesƀ;ESಒಓಛ技qual;쀀⪯̸lantEqual;拠ĀeiಫಹverseElement;戌ghtTriangleƀ;BEೋೌ೒拫ar;쀀⧐̸qual;拭ĀquೝഌuareSuĀbp೨೹setĀ;E೰ೳ쀀⊏̸qual;拢ersetĀ;Eഃആ쀀⊐̸qual;拣ƀbcpഓതൎsetĀ;Eഛഞ쀀⊂⃒qual;抈ceedsȀ;ESTലള഻െ抁qual;쀀⪰̸lantEqual;拡ilde;쀀≿̸ersetĀ;E൘൛쀀⊃⃒qual;抉ildeȀ;EFT൮൯൵ൿ扁qual;扄ullEqual;扇ilde;扉erticalBar;戤cr;쀀𝒩ilde耻Ñ䃑;䎝܀Eacdfgmoprstuvලෂ෉෕ෛ෠෧෼ขภยา฿ไlig;䅒cute耻Ó䃓Āiy෎ීrc耻Ô䃔;䐞blac;䅐r;쀀𝔒rave耻Ò䃒ƀaei෮ෲ෶cr;䅌ga;䎩cron;䎟pf;쀀𝕆enCurlyĀDQฎบoubleQuote;怜uote;怘;橔Āclวฬr;쀀𝒪ash耻Ø䃘iŬื฼de耻Õ䃕es;樷ml耻Ö䃖erĀBP๋๠Āar๐๓r;怾acĀek๚๜;揞et;掴arenthesis;揜Ҁacfhilors๿ງຊຏຒດຝະ໼rtialD;戂y;䐟r;쀀𝔓i;䎦;䎠usMinus;䂱Āipຢອncareplanåڝf;愙Ȁ;eio຺ູ໠໤檻cedesȀ;EST່້໏໚扺qual;檯lantEqual;扼ilde;找me;怳Ādp໩໮uct;戏ortionĀ;aȥ໹l;戝Āci༁༆r;쀀𝒫;䎨ȀUfos༑༖༛༟OT耻\"䀢r;쀀𝔔pf;愚cr;쀀𝒬؀BEacefhiorsu༾གྷཇའཱིྦྷྪྭ႖ႩႴႾarr;椐G耻®䂮ƀcnrཎནབute;䅔g;柫rĀ;tཛྷཝ憠l;椖ƀaeyཧཬཱron;䅘dil;䅖;䐠Ā;vླྀཹ愜erseĀEUྂྙĀlq྇ྎement;戋uilibrium;懋pEquilibrium;楯r»ཹo;䎡ghtЀACDFTUVa࿁࿫࿳ဢဨၛႇϘĀnr࿆࿒gleBracket;柩rowƀ;BL࿜࿝࿡憒ar;懥eftArrow;懄eiling;按oǵ࿹\0စbleBracket;柧nǔည\0နeeVector;楝ectorĀ;Bဝသ懂ar;楕loor;挋Āerိ၃eƀ;AVဵံြ抢rrow;憦ector;楛iangleƀ;BEၐၑၕ抳ar;槐qual;抵pƀDTVၣၮၸownVector;楏eeVector;楜ectorĀ;Bႂႃ憾ar;楔ectorĀ;B႑႒懀ar;楓Āpuႛ႞f;愝ndImplies;楰ightarrow;懛ĀchႹႼr;愛;憱leDelayed;槴ڀHOacfhimoqstuფჱჷჽᄙᄞᅑᅖᅡᅧᆵᆻᆿĀCcჩხHcy;䐩y;䐨FTcy;䐬cute;䅚ʀ;aeiyᄈᄉᄎᄓᄗ檼ron;䅠dil;䅞rc;䅜;䐡r;쀀𝔖ortȀDLRUᄪᄴᄾᅉownArrow»ОeftArrow»࢚ightArrow»࿝pArrow;憑gma;䎣allCircle;战pf;쀀𝕊ɲᅭ\0\0ᅰt;戚areȀ;ISUᅻᅼᆉᆯ斡ntersection;抓uĀbpᆏᆞsetĀ;Eᆗᆘ抏qual;抑ersetĀ;Eᆨᆩ抐qual;抒nion;抔cr;쀀𝒮ar;拆ȀbcmpᇈᇛሉላĀ;sᇍᇎ拐etĀ;Eᇍᇕqual;抆ĀchᇠህeedsȀ;ESTᇭᇮᇴᇿ扻qual;檰lantEqual;扽ilde;承Tháྌ;我ƀ;esሒሓሣ拑rsetĀ;Eሜም抃qual;抇et»ሓրHRSacfhiorsሾቄ቉ቕ቞ቱቶኟዂወዑORN耻Þ䃞ADE;愢ĀHc቎ቒcy;䐋y;䐦Ābuቚቜ;䀉;䎤ƀaeyብቪቯron;䅤dil;䅢;䐢r;쀀𝔗Āeiቻ኉ǲኀ\0ኇefore;戴a;䎘Ācn኎ኘkSpace;쀀\u205F\u200ASpace;怉ldeȀ;EFTካኬኲኼ戼qual;扃ullEqual;扅ilde;扈pf;쀀𝕋ipleDot;惛Āctዖዛr;쀀𝒯rok;䅦ૡዷጎጚጦ\0ጬጱ\0\0\0\0\0ጸጽ፷ᎅ\0᏿ᐄᐊᐐĀcrዻጁute耻Ú䃚rĀ;oጇገ憟cir;楉rǣጓ\0጖y;䐎ve;䅬Āiyጞጣrc耻Û䃛;䐣blac;䅰r;쀀𝔘rave耻Ù䃙acr;䅪Ādiፁ፩erĀBPፈ፝Āarፍፐr;䁟acĀekፗፙ;揟et;掵arenthesis;揝onĀ;P፰፱拃lus;抎Āgp፻፿on;䅲f;쀀𝕌ЀADETadps᎕ᎮᎸᏄϨᏒᏗᏳrrowƀ;BDᅐᎠᎤar;椒ownArrow;懅ownArrow;憕quilibrium;楮eeĀ;AᏋᏌ报rrow;憥ownáϳerĀLRᏞᏨeftArrow;憖ightArrow;憗iĀ;lᏹᏺ䏒on;䎥ing;䅮cr;쀀𝒰ilde;䅨ml耻Ü䃜ҀDbcdefosvᐧᐬᐰᐳᐾᒅᒊᒐᒖash;披ar;櫫y;䐒ashĀ;lᐻᐼ抩;櫦Āerᑃᑅ;拁ƀbtyᑌᑐᑺar;怖Ā;iᑏᑕcalȀBLSTᑡᑥᑪᑴar;戣ine;䁼eparator;杘ilde;所ThinSpace;怊r;쀀𝔙pf;쀀𝕍cr;쀀𝒱dash;抪ʀcefosᒧᒬᒱᒶᒼirc;䅴dge;拀r;쀀𝔚pf;쀀𝕎cr;쀀𝒲Ȁfiosᓋᓐᓒᓘr;쀀𝔛;䎞pf;쀀𝕏cr;쀀𝒳ҀAIUacfosuᓱᓵᓹᓽᔄᔏᔔᔚᔠcy;䐯cy;䐇cy;䐮cute耻Ý䃝Āiyᔉᔍrc;䅶;䐫r;쀀𝔜pf;쀀𝕐cr;쀀𝒴ml;䅸ЀHacdefosᔵᔹᔿᕋᕏᕝᕠᕤcy;䐖cute;䅹Āayᕄᕉron;䅽;䐗ot;䅻ǲᕔ\0ᕛoWidtè૙a;䎖r;愨pf;愤cr;쀀𝒵௡ᖃᖊᖐ\0ᖰᖶᖿ\0\0\0\0ᗆᗛᗫᙟ᙭\0ᚕ᚛ᚲᚹ\0ᚾcute耻á䃡reve;䄃̀;Ediuyᖜᖝᖡᖣᖨᖭ戾;쀀∾̳;房rc耻â䃢te肻´̆;䐰lig耻æ䃦Ā;r²ᖺ;쀀𝔞rave耻à䃠ĀepᗊᗖĀfpᗏᗔsym;愵èᗓha;䎱ĀapᗟcĀclᗤᗧr;䄁g;樿ɤᗰ\0\0ᘊʀ;adsvᗺᗻᗿᘁᘇ戧nd;橕;橜lope;橘;橚΀;elmrszᘘᘙᘛᘞᘿᙏᙙ戠;榤e»ᘙsdĀ;aᘥᘦ戡ѡᘰᘲᘴᘶᘸᘺᘼᘾ;榨;榩;榪;榫;榬;榭;榮;榯tĀ;vᙅᙆ戟bĀ;dᙌᙍ抾;榝Āptᙔᙗh;戢»¹arr;捼Āgpᙣᙧon;䄅f;쀀𝕒΀;Eaeiop዁ᙻᙽᚂᚄᚇᚊ;橰cir;橯;扊d;手s;䀧roxĀ;e዁ᚒñᚃing耻å䃥ƀctyᚡᚦᚨr;쀀𝒶;䀪mpĀ;e዁ᚯñʈilde耻ã䃣ml耻ä䃤Āciᛂᛈoninôɲnt;樑ࠀNabcdefiklnoprsu᛭ᛱᜰ᜼ᝃᝈ᝸᝽០៦ᠹᡐᜍ᤽᥈ᥰot;櫭Ācrᛶ᜞kȀcepsᜀᜅᜍᜓong;扌psilon;䏶rime;怵imĀ;e᜚᜛戽q;拍Ŷᜢᜦee;抽edĀ;gᜬᜭ挅e»ᜭrkĀ;t፜᜷brk;掶Āoyᜁᝁ;䐱quo;怞ʀcmprtᝓ᝛ᝡᝤᝨausĀ;eĊĉptyv;榰séᜌnoõēƀahwᝯ᝱ᝳ;䎲;愶een;扬r;쀀𝔟g΀costuvwឍឝឳេ៕៛៞ƀaiuបពរðݠrc;旯p»፱ƀdptឤឨឭot;樀lus;樁imes;樂ɱឹ\0\0ើcup;樆ar;昅riangleĀdu៍្own;施p;斳plus;樄eåᑄåᒭarow;植ƀako៭ᠦᠵĀcn៲ᠣkƀlst៺֫᠂ozenge;槫riangleȀ;dlr᠒᠓᠘᠝斴own;斾eft;旂ight;斸k;搣Ʊᠫ\0ᠳƲᠯ\0ᠱ;斒;斑4;斓ck;斈ĀeoᠾᡍĀ;qᡃᡆ쀀=⃥uiv;쀀≡⃥t;挐Ȁptwxᡙᡞᡧᡬf;쀀𝕓Ā;tᏋᡣom»Ꮜtie;拈؀DHUVbdhmptuvᢅᢖᢪᢻᣗᣛᣬ᣿ᤅᤊᤐᤡȀLRlrᢎᢐᢒᢔ;敗;敔;敖;敓ʀ;DUduᢡᢢᢤᢦᢨ敐;敦;敩;敤;敧ȀLRlrᢳᢵᢷᢹ;敝;敚;敜;教΀;HLRhlrᣊᣋᣍᣏᣑᣓᣕ救;敬;散;敠;敫;敢;敟ox;槉ȀLRlrᣤᣦᣨᣪ;敕;敒;攐;攌ʀ;DUduڽ᣷᣹᣻᣽;敥;敨;攬;攴inus;抟lus;択imes;抠ȀLRlrᤙᤛᤝ᤟;敛;敘;攘;攔΀;HLRhlrᤰᤱᤳᤵᤷ᤻᤹攂;敪;敡;敞;攼;攤;攜Āevģ᥂bar耻¦䂦Ȁceioᥑᥖᥚᥠr;쀀𝒷mi;恏mĀ;e᜚᜜lƀ;bhᥨᥩᥫ䁜;槅sub;柈Ŭᥴ᥾lĀ;e᥹᥺怢t»᥺pƀ;Eeįᦅᦇ;檮Ā;qۜۛೡᦧ\0᧨ᨑᨕᨲ\0ᨷᩐ\0\0᪴\0\0᫁\0\0ᬡᬮ᭍᭒\0᯽\0ᰌƀcpr᦭ᦲ᧝ute;䄇̀;abcdsᦿᧀᧄ᧊᧕᧙戩nd;橄rcup;橉Āau᧏᧒p;橋p;橇ot;橀;쀀∩︀Āeo᧢᧥t;恁îړȀaeiu᧰᧻ᨁᨅǰ᧵\0᧸s;橍on;䄍dil耻ç䃧rc;䄉psĀ;sᨌᨍ橌m;橐ot;䄋ƀdmnᨛᨠᨦil肻¸ƭptyv;榲t脀¢;eᨭᨮ䂢räƲr;쀀𝔠ƀceiᨽᩀᩍy;䑇ckĀ;mᩇᩈ朓ark»ᩈ;䏇r΀;Ecefms᩟᩠ᩢᩫ᪤᪪᪮旋;槃ƀ;elᩩᩪᩭ䋆q;扗eɡᩴ\0\0᪈rrowĀlr᩼᪁eft;憺ight;憻ʀRSacd᪒᪔᪖᪚᪟»ཇ;擈st;抛irc;抚ash;抝nint;樐id;櫯cir;槂ubsĀ;u᪻᪼晣it»᪼ˬ᫇᫔᫺\0ᬊonĀ;eᫍᫎ䀺Ā;qÇÆɭ᫙\0\0᫢aĀ;t᫞᫟䀬;䁀ƀ;fl᫨᫩᫫戁îᅠeĀmx᫱᫶ent»᫩eóɍǧ᫾\0ᬇĀ;dኻᬂot;橭nôɆƀfryᬐᬔᬗ;쀀𝕔oäɔ脀©;sŕᬝr;愗Āaoᬥᬩrr;憵ss;朗Ācuᬲᬷr;쀀𝒸Ābpᬼ᭄Ā;eᭁᭂ櫏;櫑Ā;eᭉᭊ櫐;櫒dot;拯΀delprvw᭠᭬᭷ᮂᮬᯔ᯹arrĀlr᭨᭪;椸;椵ɰ᭲\0\0᭵r;拞c;拟arrĀ;p᭿ᮀ憶;椽̀;bcdosᮏᮐᮖᮡᮥᮨ截rcap;橈Āauᮛᮞp;橆p;橊ot;抍r;橅;쀀∪︀Ȁalrv᮵ᮿᯞᯣrrĀ;mᮼᮽ憷;椼yƀevwᯇᯔᯘqɰᯎ\0\0ᯒreã᭳uã᭵ee;拎edge;拏en耻¤䂤earrowĀlrᯮ᯳eft»ᮀight»ᮽeäᯝĀciᰁᰇoninôǷnt;戱lcty;挭ঀAHabcdefhijlorstuwz᰸᰻᰿ᱝᱩᱵᲊᲞᲬᲷ᳻᳿ᴍᵻᶑᶫᶻ᷆᷍rò΁ar;楥Ȁglrs᱈ᱍ᱒᱔ger;怠eth;愸òᄳhĀ;vᱚᱛ怐»ऊūᱡᱧarow;椏aã̕Āayᱮᱳron;䄏;䐴ƀ;ao̲ᱼᲄĀgrʿᲁr;懊tseq;橷ƀglmᲑᲔᲘ耻°䂰ta;䎴ptyv;榱ĀirᲣᲨsht;楿;쀀𝔡arĀlrᲳᲵ»ࣜ»သʀaegsv᳂͸᳖᳜᳠mƀ;oș᳊᳔ndĀ;ș᳑uit;晦amma;䏝in;拲ƀ;io᳧᳨᳸䃷de脀÷;o᳧ᳰntimes;拇nø᳷cy;䑒cɯᴆ\0\0ᴊrn;挞op;挍ʀlptuwᴘᴝᴢᵉᵕlar;䀤f;쀀𝕕ʀ;emps̋ᴭᴷᴽᵂqĀ;d͒ᴳot;扑inus;戸lus;戔quare;抡blebarwedgåúnƀadhᄮᵝᵧownarrowóᲃarpoonĀlrᵲᵶefôᲴighôᲶŢᵿᶅkaro÷གɯᶊ\0\0ᶎrn;挟op;挌ƀcotᶘᶣᶦĀryᶝᶡ;쀀𝒹;䑕l;槶rok;䄑Ādrᶰᶴot;拱iĀ;fᶺ᠖斿Āah᷀᷃ròЩaòྦangle;榦Āci᷒ᷕy;䑟grarr;柿ऀDacdefglmnopqrstuxḁḉḙḸոḼṉṡṾấắẽỡἪἷὄ὎὚ĀDoḆᴴoôᲉĀcsḎḔute耻é䃩ter;橮ȀaioyḢḧḱḶron;䄛rĀ;cḭḮ扖耻ê䃪lon;払;䑍ot;䄗ĀDrṁṅot;扒;쀀𝔢ƀ;rsṐṑṗ檚ave耻è䃨Ā;dṜṝ檖ot;檘Ȁ;ilsṪṫṲṴ檙nters;揧;愓Ā;dṹṺ檕ot;檗ƀapsẅẉẗcr;䄓tyƀ;svẒẓẕ戅et»ẓpĀ1;ẝẤĳạả;怄;怅怃ĀgsẪẬ;䅋p;怂ĀgpẴẸon;䄙f;쀀𝕖ƀalsỄỎỒrĀ;sỊị拕l;槣us;橱iƀ;lvỚớở䎵on»ớ;䏵ȀcsuvỪỳἋἣĀioữḱrc»Ḯɩỹ\0\0ỻíՈantĀglἂἆtr»ṝess»Ṻƀaeiἒ἖Ἒls;䀽st;扟vĀ;DȵἠD;橸parsl;槥ĀDaἯἳot;打rr;楱ƀcdiἾὁỸr;愯oô͒ĀahὉὋ;䎷耻ð䃰Āmrὓὗl耻ë䃫o;悬ƀcipὡὤὧl;䀡sôծĀeoὬὴctatioîՙnentialåչৡᾒ\0ᾞ\0ᾡᾧ\0\0ῆῌ\0ΐ\0ῦῪ\u2000\0\u2008⁚llingdotseñṄy;䑄male;晀ƀilrᾭᾳ῁lig;耀ﬃɩᾹ\0\0᾽g;耀ﬀig;耀ﬄ;쀀𝔣lig;耀ﬁlig;쀀fjƀaltῙ῜ῡt;晭ig;耀ﬂns;斱of;䆒ǰ΅\0ῳf;쀀𝕗ĀakֿῷĀ;vῼ´拔;櫙artint;樍Āao‌⁕Ācs‑⁒α‚‰‸⁅⁈\0⁐β•‥‧‪‬\0‮耻½䂽;慓耻¼䂼;慕;慙;慛Ƴ‴\0‶;慔;慖ʴ‾⁁\0\0⁃耻¾䂾;慗;慜5;慘ƶ⁌\0⁎;慚;慝8;慞l;恄wn;挢cr;쀀𝒻ࢀEabcdefgijlnorstv₂₉₟₥₰₴⃰⃵⃺⃿℃ℒℸ̗ℾ⅒↞Ā;lٍ₇;檌ƀcmpₐₕ₝ute;䇵maĀ;dₜ᳚䎳;檆reve;䄟Āiy₪₮rc;䄝;䐳ot;䄡Ȁ;lqsؾق₽⃉ƀ;qsؾٌ⃄lanô٥Ȁ;cdl٥⃒⃥⃕c;檩otĀ;o⃜⃝檀Ā;l⃢⃣檂;檄Ā;e⃪⃭쀀⋛︀s;檔r;쀀𝔤Ā;gٳ؛mel;愷cy;䑓Ȁ;Eajٚℌℎℐ;檒;檥;檤ȀEaesℛℝ℩ℴ;扩pĀ;p℣ℤ檊rox»ℤĀ;q℮ℯ檈Ā;q℮ℛim;拧pf;쀀𝕘Āci⅃ⅆr;愊mƀ;el٫ⅎ⅐;檎;檐茀>;cdlqr׮ⅠⅪⅮⅳⅹĀciⅥⅧ;檧r;橺ot;拗Par;榕uest;橼ʀadelsↄⅪ←ٖ↛ǰ↉\0↎proø₞r;楸qĀlqؿ↖lesó₈ií٫Āen↣↭rtneqq;쀀≩︀Å↪ԀAabcefkosy⇄⇇⇱⇵⇺∘∝∯≨≽ròΠȀilmr⇐⇔⇗⇛rsðᒄf»․ilôکĀdr⇠⇤cy;䑊ƀ;cwࣴ⇫⇯ir;楈;憭ar;意irc;䄥ƀalr∁∎∓rtsĀ;u∉∊晥it»∊lip;怦con;抹r;쀀𝔥sĀew∣∩arow;椥arow;椦ʀamopr∺∾≃≞≣rr;懿tht;戻kĀlr≉≓eftarrow;憩ightarrow;憪f;쀀𝕙bar;怕ƀclt≯≴≸r;쀀𝒽asè⇴rok;䄧Ābp⊂⊇ull;恃hen»ᱛૡ⊣\0⊪\0⊸⋅⋎\0⋕⋳\0\0⋸⌢⍧⍢⍿\0⎆⎪⎴cute耻í䃭ƀ;iyݱ⊰⊵rc耻î䃮;䐸Ācx⊼⊿y;䐵cl耻¡䂡ĀfrΟ⋉;쀀𝔦rave耻ì䃬Ȁ;inoܾ⋝⋩⋮Āin⋢⋦nt;樌t;戭fin;槜ta;愩lig;䄳ƀaop⋾⌚⌝ƀcgt⌅⌈⌗r;䄫ƀelpܟ⌏⌓inåގarôܠh;䄱f;抷ed;䆵ʀ;cfotӴ⌬⌱⌽⍁are;愅inĀ;t⌸⌹戞ie;槝doô⌙ʀ;celpݗ⍌⍐⍛⍡al;抺Āgr⍕⍙eróᕣã⍍arhk;樗rod;樼Ȁcgpt⍯⍲⍶⍻y;䑑on;䄯f;쀀𝕚a;䎹uest耻¿䂿Āci⎊⎏r;쀀𝒾nʀ;EdsvӴ⎛⎝⎡ӳ;拹ot;拵Ā;v⎦⎧拴;拳Ā;iݷ⎮lde;䄩ǫ⎸\0⎼cy;䑖l耻ï䃯̀cfmosu⏌⏗⏜⏡⏧⏵Āiy⏑⏕rc;䄵;䐹r;쀀𝔧ath;䈷pf;쀀𝕛ǣ⏬\0⏱r;쀀𝒿rcy;䑘kcy;䑔Ѐacfghjos␋␖␢␧␭␱␵␻ppaĀ;v␓␔䎺;䏰Āey␛␠dil;䄷;䐺r;쀀𝔨reen;䄸cy;䑅cy;䑜pf;쀀𝕜cr;쀀𝓀஀ABEHabcdefghjlmnoprstuv⑰⒁⒆⒍⒑┎┽╚▀♎♞♥♹♽⚚⚲⛘❝❨➋⟀⠁⠒ƀart⑷⑺⑼rò৆òΕail;椛arr;椎Ā;gঔ⒋;檋ar;楢ॣ⒥\0⒪\0⒱\0\0\0\0\0⒵Ⓔ\0ⓆⓈⓍ\0⓹ute;䄺mptyv;榴raîࡌbda;䎻gƀ;dlࢎⓁⓃ;榑åࢎ;檅uo耻«䂫rЀ;bfhlpst࢙ⓞⓦⓩ⓫⓮⓱⓵Ā;f࢝ⓣs;椟s;椝ë≒p;憫l;椹im;楳l;憢ƀ;ae⓿─┄檫il;椙Ā;s┉┊檭;쀀⪭︀ƀabr┕┙┝rr;椌rk;杲Āak┢┬cĀek┨┪;䁻;䁛Āes┱┳;榋lĀdu┹┻;榏;榍Ȁaeuy╆╋╖╘ron;䄾Ādi═╔il;䄼ìࢰâ┩;䐻Ȁcqrs╣╦╭╽a;椶uoĀ;rนᝆĀdu╲╷har;楧shar;楋h;憲ʀ;fgqs▋▌উ◳◿扤tʀahlrt▘▤▷◂◨rrowĀ;t࢙□aé⓶arpoonĀdu▯▴own»њp»०eftarrows;懇ightƀahs◍◖◞rrowĀ;sࣴࢧarpoonó྘quigarro÷⇰hreetimes;拋ƀ;qs▋ও◺lanôবʀ;cdgsব☊☍☝☨c;檨otĀ;o☔☕橿Ā;r☚☛檁;檃Ā;e☢☥쀀⋚︀s;檓ʀadegs☳☹☽♉♋pproøⓆot;拖qĀgq♃♅ôউgtò⒌ôছiíলƀilr♕࣡♚sht;楼;쀀𝔩Ā;Eজ♣;檑š♩♶rĀdu▲♮Ā;l॥♳;楪lk;斄cy;䑙ʀ;achtੈ⚈⚋⚑⚖rò◁orneòᴈard;楫ri;旺Āio⚟⚤dot;䅀ustĀ;a⚬⚭掰che»⚭ȀEaes⚻⚽⛉⛔;扨pĀ;p⛃⛄檉rox»⛄Ā;q⛎⛏檇Ā;q⛎⚻im;拦Ѐabnoptwz⛩⛴⛷✚✯❁❇❐Ānr⛮⛱g;柬r;懽rëࣁgƀlmr⛿✍✔eftĀar০✇ightá৲apsto;柼ightá৽parrowĀlr✥✩efô⓭ight;憬ƀafl✶✹✽r;榅;쀀𝕝us;樭imes;樴š❋❏st;戗áፎƀ;ef❗❘᠀旊nge»❘arĀ;l❤❥䀨t;榓ʀachmt❳❶❼➅➇ròࢨorneòᶌarĀ;d྘➃;業;怎ri;抿̀achiqt➘➝ੀ➢➮➻quo;怹r;쀀𝓁mƀ;egল➪➬;檍;檏Ābu┪➳oĀ;rฟ➹;怚rok;䅂萀<;cdhilqrࠫ⟒☹⟜⟠⟥⟪⟰Āci⟗⟙;檦r;橹reå◲mes;拉arr;楶uest;橻ĀPi⟵⟹ar;榖ƀ;ef⠀भ᠛旃rĀdu⠇⠍shar;楊har;楦Āen⠗⠡rtneqq;쀀≨︀Å⠞܀Dacdefhilnopsu⡀⡅⢂⢎⢓⢠⢥⢨⣚⣢⣤ઃ⣳⤂Dot;戺Ȁclpr⡎⡒⡣⡽r耻¯䂯Āet⡗⡙;時Ā;e⡞⡟朠se»⡟Ā;sျ⡨toȀ;dluျ⡳⡷⡻owîҌefôएðᏑker;斮Āoy⢇⢌mma;権;䐼ash;怔asuredangle»ᘦr;쀀𝔪o;愧ƀcdn⢯⢴⣉ro耻µ䂵Ȁ;acdᑤ⢽⣀⣄sôᚧir;櫰ot肻·Ƶusƀ;bd⣒ᤃ⣓戒Ā;uᴼ⣘;横ţ⣞⣡p;櫛ò−ðઁĀdp⣩⣮els;抧f;쀀𝕞Āct⣸⣽r;쀀𝓂pos»ᖝƀ;lm⤉⤊⤍䎼timap;抸ఀGLRVabcdefghijlmoprstuvw⥂⥓⥾⦉⦘⧚⧩⨕⨚⩘⩝⪃⪕⪤⪨⬄⬇⭄⭿⮮ⰴⱧⱼ⳩Āgt⥇⥋;쀀⋙̸Ā;v⥐௏쀀≫⃒ƀelt⥚⥲⥶ftĀar⥡⥧rrow;懍ightarrow;懎;쀀⋘̸Ā;v⥻ే쀀≪⃒ightarrow;懏ĀDd⦎⦓ash;抯ash;抮ʀbcnpt⦣⦧⦬⦱⧌la»˞ute;䅄g;쀀∠⃒ʀ;Eiop඄⦼⧀⧅⧈;쀀⩰̸d;쀀≋̸s;䅉roø඄urĀ;a⧓⧔普lĀ;s⧓ସǳ⧟\0⧣p肻\xA0ଷmpĀ;e௹ఀʀaeouy⧴⧾⨃⨐⨓ǰ⧹\0⧻;橃on;䅈dil;䅆ngĀ;dൾ⨊ot;쀀⩭̸p;橂;䐽ash;怓΀;Aadqsxஒ⨩⨭⨻⩁⩅⩐rr;懗rĀhr⨳⨶k;椤Ā;oᏲᏰot;쀀≐̸uiöୣĀei⩊⩎ar;椨í஘istĀ;s஠டr;쀀𝔫ȀEest௅⩦⩹⩼ƀ;qs஼⩭௡ƀ;qs஼௅⩴lanô௢ií௪Ā;rஶ⪁»ஷƀAap⪊⪍⪑rò⥱rr;憮ar;櫲ƀ;svྍ⪜ྌĀ;d⪡⪢拼;拺cy;䑚΀AEadest⪷⪺⪾⫂⫅⫶⫹rò⥦;쀀≦̸rr;憚r;急Ȁ;fqs఻⫎⫣⫯tĀar⫔⫙rro÷⫁ightarro÷⪐ƀ;qs఻⪺⫪lanôౕĀ;sౕ⫴»శiíౝĀ;rవ⫾iĀ;eచథiäඐĀpt⬌⬑f;쀀𝕟膀¬;in⬙⬚⬶䂬nȀ;Edvஉ⬤⬨⬮;쀀⋹̸ot;쀀⋵̸ǡஉ⬳⬵;拷;拶iĀ;vಸ⬼ǡಸ⭁⭃;拾;拽ƀaor⭋⭣⭩rȀ;ast୻⭕⭚⭟lleì୻l;쀀⫽⃥;쀀∂̸lint;樔ƀ;ceಒ⭰⭳uåಥĀ;cಘ⭸Ā;eಒ⭽ñಘȀAait⮈⮋⮝⮧rò⦈rrƀ;cw⮔⮕⮙憛;쀀⤳̸;쀀↝̸ghtarrow»⮕riĀ;eೋೖ΀chimpqu⮽⯍⯙⬄୸⯤⯯Ȁ;cerല⯆ഷ⯉uå൅;쀀𝓃ortɭ⬅\0\0⯖ará⭖mĀ;e൮⯟Ā;q൴൳suĀbp⯫⯭å೸åഋƀbcp⯶ⰑⰙȀ;Ees⯿ⰀഢⰄ抄;쀀⫅̸etĀ;eഛⰋqĀ;qണⰀcĀ;eലⰗñസȀ;EesⰢⰣൟⰧ抅;쀀⫆̸etĀ;e൘ⰮqĀ;qൠⰣȀgilrⰽⰿⱅⱇìௗlde耻ñ䃱çృiangleĀlrⱒⱜeftĀ;eచⱚñదightĀ;eೋⱥñ೗Ā;mⱬⱭ䎽ƀ;esⱴⱵⱹ䀣ro;愖p;怇ҀDHadgilrsⲏⲔⲙⲞⲣⲰⲶⳓⳣash;抭arr;椄p;쀀≍⃒ash;抬ĀetⲨⲬ;쀀≥⃒;쀀>⃒nfin;槞ƀAetⲽⳁⳅrr;椂;쀀≤⃒Ā;rⳊⳍ쀀<⃒ie;쀀⊴⃒ĀAtⳘⳜrr;椃rie;쀀⊵⃒im;쀀∼⃒ƀAan⳰⳴ⴂrr;懖rĀhr⳺⳽k;椣Ā;oᏧᏥear;椧ቓ᪕\0\0\0\0\0\0\0\0\0\0\0\0\0ⴭ\0ⴸⵈⵠⵥ⵲ⶄᬇ\0\0ⶍⶫ\0ⷈⷎ\0ⷜ⸙⸫⸾⹃Ācsⴱ᪗ute耻ó䃳ĀiyⴼⵅrĀ;c᪞ⵂ耻ô䃴;䐾ʀabios᪠ⵒⵗǈⵚlac;䅑v;樸old;榼lig;䅓Ācr⵩⵭ir;榿;쀀𝔬ͯ⵹\0\0⵼\0ⶂn;䋛ave耻ò䃲;槁Ābmⶈ෴ar;榵Ȁacitⶕ⶘ⶥⶨrò᪀Āir⶝ⶠr;榾oss;榻nå๒;槀ƀaeiⶱⶵⶹcr;䅍ga;䏉ƀcdnⷀⷅǍron;䎿;榶pf;쀀𝕠ƀaelⷔ⷗ǒr;榷rp;榹΀;adiosvⷪⷫⷮ⸈⸍⸐⸖戨rò᪆Ȁ;efmⷷⷸ⸂⸅橝rĀ;oⷾⷿ愴f»ⷿ耻ª䂪耻º䂺gof;抶r;橖lope;橗;橛ƀclo⸟⸡⸧ò⸁ash耻ø䃸l;折iŬⸯ⸴de耻õ䃵esĀ;aǛ⸺s;樶ml耻ö䃶bar;挽ૡ⹞\0⹽\0⺀⺝\0⺢⺹\0\0⻋ຜ\0⼓\0\0⼫⾼\0⿈rȀ;astЃ⹧⹲຅脀¶;l⹭⹮䂶leìЃɩ⹸\0\0⹻m;櫳;櫽y;䐿rʀcimpt⺋⺏⺓ᡥ⺗nt;䀥od;䀮il;怰enk;怱r;쀀𝔭ƀimo⺨⺰⺴Ā;v⺭⺮䏆;䏕maô੶ne;明ƀ;tv⺿⻀⻈䏀chfork»´;䏖Āau⻏⻟nĀck⻕⻝kĀ;h⇴⻛;愎ö⇴sҀ;abcdemst⻳⻴ᤈ⻹⻽⼄⼆⼊⼎䀫cir;樣ir;樢Āouᵀ⼂;樥;橲n肻±ຝim;樦wo;樧ƀipu⼙⼠⼥ntint;樕f;쀀𝕡nd耻£䂣Ԁ;Eaceinosu່⼿⽁⽄⽇⾁⾉⾒⽾⾶;檳p;檷uå໙Ā;c໎⽌̀;acens່⽙⽟⽦⽨⽾pproø⽃urlyeñ໙ñ໎ƀaes⽯⽶⽺pprox;檹qq;檵im;拨iíໟmeĀ;s⾈ຮ怲ƀEas⽸⾐⽺ð⽵ƀdfp໬⾙⾯ƀals⾠⾥⾪lar;挮ine;挒urf;挓Ā;t໻⾴ï໻rel;抰Āci⿀⿅r;쀀𝓅;䏈ncsp;怈̀fiopsu⿚⋢⿟⿥⿫⿱r;쀀𝔮pf;쀀𝕢rime;恗cr;쀀𝓆ƀaeo⿸〉〓tĀei⿾々rnionóڰnt;樖stĀ;e【】䀿ñἙô༔઀ABHabcdefhilmnoprstux぀けさすムㄎㄫㅇㅢㅲㆎ㈆㈕㈤㈩㉘㉮㉲㊐㊰㊷ƀartぇおがròႳòϝail;検aròᱥar;楤΀cdenqrtとふへみわゔヌĀeuねぱ;쀀∽̱te;䅕iãᅮmptyv;榳gȀ;del࿑らるろ;榒;榥å࿑uo耻»䂻rր;abcfhlpstw࿜ガクシスゼゾダッデナp;極Ā;f࿠ゴs;椠;椳s;椞ë≝ð✮l;楅im;楴l;憣;憝Āaiパフil;椚oĀ;nホボ戶aló༞ƀabrョリヮrò៥rk;杳ĀakンヽcĀekヹ・;䁽;䁝Āes㄂㄄;榌lĀduㄊㄌ;榎;榐Ȁaeuyㄗㄜㄧㄩron;䅙Ādiㄡㄥil;䅗ì࿲âヺ;䑀Ȁclqsㄴㄷㄽㅄa;椷dhar;楩uoĀ;rȎȍh;憳ƀacgㅎㅟངlȀ;ipsླྀㅘㅛႜnåႻarôྩt;断ƀilrㅩဣㅮsht;楽;쀀𝔯ĀaoㅷㆆrĀduㅽㅿ»ѻĀ;l႑ㆄ;楬Ā;vㆋㆌ䏁;䏱ƀgns㆕ㇹㇼht̀ahlrstㆤㆰ㇂㇘㇤㇮rrowĀ;t࿜ㆭaéトarpoonĀduㆻㆿowîㅾp»႒eftĀah㇊㇐rrowó࿪arpoonóՑightarrows;應quigarro÷ニhreetimes;拌g;䋚ingdotseñἲƀahm㈍㈐㈓rò࿪aòՑ;怏oustĀ;a㈞㈟掱che»㈟mid;櫮Ȁabpt㈲㈽㉀㉒Ānr㈷㈺g;柭r;懾rëဃƀafl㉇㉊㉎r;榆;쀀𝕣us;樮imes;樵Āap㉝㉧rĀ;g㉣㉤䀩t;榔olint;樒arò㇣Ȁachq㉻㊀Ⴜ㊅quo;怺r;쀀𝓇Ābu・㊊oĀ;rȔȓƀhir㊗㊛㊠reåㇸmes;拊iȀ;efl㊪ၙᠡ㊫方tri;槎luhar;楨;愞ൡ㋕㋛㋟㌬㌸㍱\0㍺㎤\0\0㏬㏰\0㐨㑈㑚㒭㒱㓊㓱\0㘖\0\0㘳cute;䅛quï➺Ԁ;Eaceinpsyᇭ㋳㋵㋿㌂㌋㌏㌟㌦㌩;檴ǰ㋺\0㋼;檸on;䅡uåᇾĀ;dᇳ㌇il;䅟rc;䅝ƀEas㌖㌘㌛;檶p;檺im;择olint;樓iíሄ;䑁otƀ;be㌴ᵇ㌵担;橦΀Aacmstx㍆㍊㍗㍛㍞㍣㍭rr;懘rĀhr㍐㍒ë∨Ā;oਸ਼਴t耻§䂧i;䀻war;椩mĀin㍩ðnuóñt;朶rĀ;o㍶⁕쀀𝔰Ȁacoy㎂㎆㎑㎠rp;景Āhy㎋㎏cy;䑉;䑈rtɭ㎙\0\0㎜iäᑤaraì⹯耻­䂭Āgm㎨㎴maƀ;fv㎱㎲㎲䏃;䏂Ѐ;deglnprካ㏅㏉㏎㏖㏞㏡㏦ot;橪Ā;q኱ኰĀ;E㏓㏔檞;檠Ā;E㏛㏜檝;檟e;扆lus;樤arr;楲aròᄽȀaeit㏸㐈㐏㐗Āls㏽㐄lsetmé㍪hp;樳parsl;槤Ādlᑣ㐔e;挣Ā;e㐜㐝檪Ā;s㐢㐣檬;쀀⪬︀ƀflp㐮㐳㑂tcy;䑌Ā;b㐸㐹䀯Ā;a㐾㐿槄r;挿f;쀀𝕤aĀdr㑍ЂesĀ;u㑔㑕晠it»㑕ƀcsu㑠㑹㒟Āau㑥㑯pĀ;sᆈ㑫;쀀⊓︀pĀ;sᆴ㑵;쀀⊔︀uĀbp㑿㒏ƀ;esᆗᆜ㒆etĀ;eᆗ㒍ñᆝƀ;esᆨᆭ㒖etĀ;eᆨ㒝ñᆮƀ;afᅻ㒦ְrť㒫ֱ»ᅼaròᅈȀcemt㒹㒾㓂㓅r;쀀𝓈tmîñiì㐕aræᆾĀar㓎㓕rĀ;f㓔ឿ昆Āan㓚㓭ightĀep㓣㓪psiloîỠhé⺯s»⡒ʀbcmnp㓻㕞ሉ㖋㖎Ҁ;Edemnprs㔎㔏㔑㔕㔞㔣㔬㔱㔶抂;櫅ot;檽Ā;dᇚ㔚ot;櫃ult;櫁ĀEe㔨㔪;櫋;把lus;檿arr;楹ƀeiu㔽㕒㕕tƀ;en㔎㕅㕋qĀ;qᇚ㔏eqĀ;q㔫㔨m;櫇Ābp㕚㕜;櫕;櫓c̀;acensᇭ㕬㕲㕹㕻㌦pproø㋺urlyeñᇾñᇳƀaes㖂㖈㌛pproø㌚qñ㌗g;晪ڀ123;Edehlmnps㖩㖬㖯ሜ㖲㖴㗀㗉㗕㗚㗟㗨㗭耻¹䂹耻²䂲耻³䂳;櫆Āos㖹㖼t;檾ub;櫘Ā;dሢ㗅ot;櫄sĀou㗏㗒l;柉b;櫗arr;楻ult;櫂ĀEe㗤㗦;櫌;抋lus;櫀ƀeiu㗴㘉㘌tƀ;enሜ㗼㘂qĀ;qሢ㖲eqĀ;q㗧㗤m;櫈Ābp㘑㘓;櫔;櫖ƀAan㘜㘠㘭rr;懙rĀhr㘦㘨ë∮Ā;oਫ਩war;椪lig耻ß䃟௡㙑㙝㙠ዎ㙳㙹\0㙾㛂\0\0\0\0\0㛛㜃\0㜉㝬\0\0\0㞇ɲ㙖\0\0㙛get;挖;䏄rë๟ƀaey㙦㙫㙰ron;䅥dil;䅣;䑂lrec;挕r;쀀𝔱Ȁeiko㚆㚝㚵㚼ǲ㚋\0㚑eĀ4fኄኁaƀ;sv㚘㚙㚛䎸ym;䏑Ācn㚢㚲kĀas㚨㚮pproø዁im»ኬsðኞĀas㚺㚮ð዁rn耻þ䃾Ǭ̟㛆⋧es膀×;bd㛏㛐㛘䃗Ā;aᤏ㛕r;樱;樰ƀeps㛡㛣㜀á⩍Ȁ;bcf҆㛬㛰㛴ot;挶ir;櫱Ā;o㛹㛼쀀𝕥rk;櫚á㍢rime;怴ƀaip㜏㜒㝤dåቈ΀adempst㜡㝍㝀㝑㝗㝜㝟ngleʀ;dlqr㜰㜱㜶㝀㝂斵own»ᶻeftĀ;e⠀㜾ñम;扜ightĀ;e㊪㝋ñၚot;旬inus;樺lus;樹b;槍ime;樻ezium;揢ƀcht㝲㝽㞁Āry㝷㝻;쀀𝓉;䑆cy;䑛rok;䅧Āio㞋㞎xô᝷headĀlr㞗㞠eftarro÷ࡏightarrow»ཝऀAHabcdfghlmoprstuw㟐㟓㟗㟤㟰㟼㠎㠜㠣㠴㡑㡝㡫㢩㣌㣒㣪㣶ròϭar;楣Ācr㟜㟢ute耻ú䃺òᅐrǣ㟪\0㟭y;䑞ve;䅭Āiy㟵㟺rc耻û䃻;䑃ƀabh㠃㠆㠋ròᎭlac;䅱aòᏃĀir㠓㠘sht;楾;쀀𝔲rave耻ù䃹š㠧㠱rĀlr㠬㠮»ॗ»ႃlk;斀Āct㠹㡍ɯ㠿\0\0㡊rnĀ;e㡅㡆挜r»㡆op;挏ri;旸Āal㡖㡚cr;䅫肻¨͉Āgp㡢㡦on;䅳f;쀀𝕦̀adhlsuᅋ㡸㡽፲㢑㢠ownáᎳarpoonĀlr㢈㢌efô㠭ighô㠯iƀ;hl㢙㢚㢜䏅»ᏺon»㢚parrows;懈ƀcit㢰㣄㣈ɯ㢶\0\0㣁rnĀ;e㢼㢽挝r»㢽op;挎ng;䅯ri;旹cr;쀀𝓊ƀdir㣙㣝㣢ot;拰lde;䅩iĀ;f㜰㣨»᠓Āam㣯㣲rò㢨l耻ü䃼angle;榧ހABDacdeflnoprsz㤜㤟㤩㤭㦵㦸㦽㧟㧤㧨㧳㧹㧽㨁㨠ròϷarĀ;v㤦㤧櫨;櫩asèϡĀnr㤲㤷grt;榜΀eknprst㓣㥆㥋㥒㥝㥤㦖appá␕othinçẖƀhir㓫⻈㥙opô⾵Ā;hᎷ㥢ïㆍĀiu㥩㥭gmá㎳Ābp㥲㦄setneqĀ;q㥽㦀쀀⊊︀;쀀⫋︀setneqĀ;q㦏㦒쀀⊋︀;쀀⫌︀Āhr㦛㦟etá㚜iangleĀlr㦪㦯eft»थight»ၑy;䐲ash»ံƀelr㧄㧒㧗ƀ;beⷪ㧋㧏ar;抻q;扚lip;拮Ābt㧜ᑨaòᑩr;쀀𝔳tré㦮suĀbp㧯㧱»ജ»൙pf;쀀𝕧roð໻tré㦴Ācu㨆㨋r;쀀𝓋Ābp㨐㨘nĀEe㦀㨖»㥾nĀEe㦒㨞»㦐igzag;榚΀cefoprs㨶㨻㩖㩛㩔㩡㩪irc;䅵Ādi㩀㩑Ābg㩅㩉ar;機eĀ;qᗺ㩏;扙erp;愘r;쀀𝔴pf;쀀𝕨Ā;eᑹ㩦atèᑹcr;쀀𝓌ૣណ㪇\0㪋\0㪐㪛\0\0㪝㪨㪫㪯\0\0㫃㫎\0㫘ៜ៟tré៑r;쀀𝔵ĀAa㪔㪗ròσrò৶;䎾ĀAa㪡㪤ròθrò৫að✓is;拻ƀdptឤ㪵㪾Āfl㪺ឩ;쀀𝕩imåឲĀAa㫇㫊ròώròਁĀcq㫒ីr;쀀𝓍Āpt៖㫜ré។Ѐacefiosu㫰㫽㬈㬌㬑㬕㬛㬡cĀuy㫶㫻te耻ý䃽;䑏Āiy㬂㬆rc;䅷;䑋n耻¥䂥r;쀀𝔶cy;䑗pf;쀀𝕪cr;쀀𝓎Ācm㬦㬩y;䑎l耻ÿ䃿Ԁacdefhiosw㭂㭈㭔㭘㭤㭩㭭㭴㭺㮀cute;䅺Āay㭍㭒ron;䅾;䐷ot;䅼Āet㭝㭡træᕟa;䎶r;쀀𝔷cy;䐶grarr;懝pf;쀀𝕫cr;쀀𝓏Ājn㮅㮇;怍j;怌".split("").map(t => t.charCodeAt(0)));
var bK = new Uint16Array("Ȁaglq\tɭ\0\0p;䀦os;䀧t;䀾t;䀼uot;䀢".split("").map(t => t.charCodeAt(0)));
var WTe;
var Lvn = new Map([[0, 65533], [128, 8364], [130, 8218], [131, 402], [132, 8222], [133, 8230], [134, 8224], [135, 8225], [136, 710], [137, 8240], [138, 352], [139, 8249], [140, 338], [142, 381], [145, 8216], [146, 8217], [147, 8220], [148, 8221], [149, 8226], [150, 8211], [151, 8212], [152, 732], [153, 8482], [154, 353], [155, 8250], [156, 339], [158, 382], [159, 376]]);
var kS = (WTe = String.fromCodePoint) !== null && WTe !== void 0 ? WTe : function (t) {
  let e = "";
  return t > 65535 && (t -= 65536, e += String.fromCharCode(t >>> 10 & 1023 | 55296), t = 56320 | t & 1023), e += String.fromCharCode(t), e;
};
function lO(t) {
  var e;
  return t >= 55296 && t <= 57343 || t > 1114111 ? 65533 : (e = Lvn.get(t)) !== null && e !== void 0 ? e : t;
}
var Vd;
(function (t) {
  t[t.VALUE_LENGTH = 49152] = "VALUE_LENGTH", t[t.BRANCH_LENGTH = 16256] = "BRANCH_LENGTH", t[t.JUMP_TABLE = 127] = "JUMP_TABLE";
})(Vd || (Vd = {}));
function XTe(t, e, r, n) {
  let i = (e & Vd.BRANCH_LENGTH) >> 7,
    s = e & Vd.JUMP_TABLE;
  if (i === 0) return s !== 0 && n === s ? r : -1;
  if (s) {
    let c = n - s;
    return c < 0 || c >= i ? -1 : t[r + c] - 1;
  }
  let a = r,
    o = a + i - 1;
  for (; a <= o;) {
    let c = a + o >>> 1,
      u = t[c];
    if (u < n) a = c + 1;else if (u > n) o = c - 1;else return t[c + i];
  }
  return -1;
}
var ZTe = /["&'<>$\x80-\uFFFF]/g;
var KRt = new Map([[34, "&quot;"], [38, "&amp;"], [39, "&apos;"], [60, "&lt;"], [62, "&gt;"]]);
var WRt = String.prototype.codePointAt != null ? (t, e) => t.codePointAt(e) : (t, e) => (t.charCodeAt(e) & 64512) === 55296 ? (t.charCodeAt(e) - 55296) * 1024 + t.charCodeAt(e + 1) - 56320 + 65536 : t.charCodeAt(e);
function dO(t) {
  let e = "",
    r = 0,
    n;
  for (; (n = ZTe.exec(t)) !== null;) {
    let i = n.index,
      s = t.charCodeAt(i),
      a = KRt.get(s);
    a !== void 0 ? (e += t.substring(r, i) + a, r = i + 1) : (e += `${t.substring(r, i)}&#x${WRt(t, i).toString(16)};`, r = ZTe.lastIndex += +((s & 64512) === 55296));
  }
  return e + t.substr(r);
}
function eRe(t, e) {
  return function (n) {
    let i,
      s = 0,
      a = "";
    for (; i = t.exec(n);) s !== i.index && (a += n.substring(s, i.index)), a += e.get(i[0].charCodeAt(0)), s = i.index + 1;
    return a + n.substring(s);
  };
}
var EK = eRe(/["&\u00A0]/g, new Map([[34, "&quot;"], [38, "&amp;"], [160, "&nbsp;"]]));
var vK = eRe(/[&<>\u00A0]/g, new Map([[38, "&amp;"], [60, "&lt;"], [62, "&gt;"], [160, "&nbsp;"]]));
var rNt = new Map(["altGlyph", "altGlyphDef", "altGlyphItem", "animateColor", "animateMotion", "animateTransform", "clipPath", "feBlend", "feColorMatrix", "feComponentTransfer", "feComposite", "feConvolveMatrix", "feDiffuseLighting", "feDisplacementMap", "feDistantLight", "feDropShadow", "feFlood", "feFuncA", "feFuncB", "feFuncG", "feFuncR", "feGaussianBlur", "feImage", "feMerge", "feMergeNode", "feMorphology", "feOffset", "fePointLight", "feSpecularLighting", "feSpotLight", "feTile", "feTurbulence", "foreignObject", "glyphRef", "linearGradient", "radialGradient", "textPath"].map(t => [t.toLowerCase(), t]));
var nNt = new Map(["definitionURL", "attributeName", "attributeType", "baseFrequency", "baseProfile", "calcMode", "clipPathUnits", "diffuseConstant", "edgeMode", "filterUnits", "glyphRef", "gradientTransform", "gradientUnits", "kernelMatrix", "kernelUnitLength", "keyPoints", "keySplines", "keyTimes", "lengthAdjust", "limitingConeAngle", "markerHeight", "markerUnits", "markerWidth", "maskContentUnits", "maskUnits", "numOctaves", "pathLength", "patternContentUnits", "patternTransform", "patternUnits", "pointsAtX", "pointsAtY", "pointsAtZ", "preserveAlpha", "preserveAspectRatio", "primitiveUnits", "refX", "refY", "repeatCount", "repeatDur", "requiredExtensions", "requiredFeatures", "specularConstant", "specularExponent", "spreadMethod", "startOffset", "stdDeviation", "stitchTiles", "surfaceScale", "systemLanguage", "tableValues", "targetX", "targetY", "textLength", "viewBox", "viewTarget", "xChannelSelector", "yChannelSelector", "zoomAndPan"].map(t => [t.toLowerCase(), t]));
var Vvn = new Set(["style", "script", "xmp", "iframe", "noembed", "noframes", "plaintext", "noscript"]);
function Gvn(t) {
  return t.replace(/"/g, "&quot;");
}
function Qvn(t, e) {
  var r;
  if (!t) return;
  let n = ((r = e.encodeEntities) !== null && r !== void 0 ? r : e.decodeEntities) === !1 ? Gvn : e.xmlMode || e.encodeEntities !== "utf8" ? dO : EK;
  return Object.keys(t).map(i => {
    var s, a;
    let o = (s = t[i]) !== null && s !== void 0 ? s : "";
    return e.xmlMode === "foreign" && (i = (a = nNt.get(i)) !== null && a !== void 0 ? a : i), !e.emptyAttrs && !e.xmlMode && o === "" ? i : `${i}="${n(o)}"`;
  }).join(" ");
}
var iNt = new Set(["area", "base", "basefont", "br", "col", "command", "embed", "frame", "hr", "img", "input", "isindex", "keygen", "link", "meta", "param", "source", "track", "wbr"]);
function nRe(t, e = {}) {
  let r = "length" in t ? t : [t],
    n = "";
  for (let i = 0; i < r.length; i++) n += zvn(r[i], e);
  return n;
}
var IK = nRe;
function zvn(t, e) {
  switch (t.type) {
    case LRt:
      return nRe(t.children, e);
    case GRt:
    case $Rt:
      return Jvn(t);
    case FRt:
      return eIn(t);
    case VRt:
      return Zvn(t);
    case qRt:
    case jRt:
    case HRt:
      return Wvn(t, e);
    case URt:
      return Xvn(t, e);
  }
}
var Yvn = new Set(["mi", "mo", "mn", "ms", "mtext", "annotation-xml", "foreignObject", "desc", "title"]);
var Kvn = new Set(["svg", "math"]);
function Wvn(t, e) {
  var r;
  e.xmlMode === "foreign" && (t.name = (r = rNt.get(t.name)) !== null && r !== void 0 ? r : t.name, t.parent && Yvn.has(t.parent.name) && (e = {
    ...e,
    xmlMode: !1
  })), !e.xmlMode && Kvn.has(t.name) && (e = {
    ...e,
    xmlMode: "foreign"
  });
  let n = `<${t.name}`,
    i = Qvn(t.attribs, e);
  return i && (n += ` ${i}`), t.children.length === 0 && (e.xmlMode ? e.selfClosingTags !== !1 : e.selfClosingTags && iNt.has(t.name)) ? (e.xmlMode || (n += " "), n += "/>") : (n += ">", t.children.length > 0 && (n += nRe(t.children, e)), (e.xmlMode || !iNt.has(t.name)) && (n += `</${t.name}>`)), n;
}
function Jvn(t) {
  return `<${t.data}>`;
}
function Xvn(t, e) {
  var r;
  let n = t.data || "";
  return ((r = e.encodeEntities) !== null && r !== void 0 ? r : e.decodeEntities) !== !1 && !(!e.xmlMode && t.parent && Vvn.has(t.parent.name)) && (n = e.xmlMode || e.encodeEntities !== "utf8" ? dO(n) : vK(n)), n;
}
function Zvn(t) {
  return `<![CDATA[${t.children[0].data}]]>`;
}
function eIn(t) {
  return `<!--${t.data}-->`;
}
function sNt(t, e) {
  return IK(t, e);
}
function tIn(t, e) {
  return Ki(t) ? t.children.map(r => sNt(r, e)).join("") : "";
}
function SK(t) {
  return Array.isArray(t) ? t.map(SK).join("") : jt(t) ? t.name === "br" ? `
` : SK(t.children) : PS(t) ? SK(t.children) : hx(t) ? t.data : "";
}
function Pg(t) {
  return Array.isArray(t) ? t.map(Pg).join("") : Ki(t) && !E3(t) ? Pg(t.children) : hx(t) ? t.data : "";
}
function fO(t) {
  return Array.isArray(t) ? t.map(fO).join("") : Ki(t) && (t.type === Zn.Tag || PS(t)) ? fO(t.children) : hx(t) ? t.data : "";
}
function BS(t) {
  return Ki(t) ? t.children : [];
}
function aNt(t) {
  return t.parent || null;
}
function iRe(t) {
  let e = aNt(t);
  if (e != null) return BS(e);
  let r = [t],
    {
      prev: n,
      next: i
    } = t;
  for (; n != null;) r.unshift(n), {
    prev: n
  } = n;
  for (; i != null;) r.push(i), {
    next: i
  } = i;
  return r;
}
function rIn(t, e) {
  var r;
  return (r = t.attribs) === null || r === void 0 ? void 0 : r[e];
}
function nIn(t, e) {
  return t.attribs != null && Object.prototype.hasOwnProperty.call(t.attribs, e) && t.attribs[e] != null;
}
function iIn(t) {
  return t.name;
}
function wK(t) {
  let {
    next: e
  } = t;
  for (; e !== null && !jt(e);) ({
    next: e
  } = e);
  return e;
}
function CK(t) {
  let {
    prev: e
  } = t;
  for (; e !== null && !jt(e);) ({
    prev: e
  } = e);
  return e;
}
function Og(t) {
  if (t.prev && (t.prev.next = t.next), t.next && (t.next.prev = t.prev), t.parent) {
    let e = t.parent.children,
      r = e.lastIndexOf(t);
    r >= 0 && e.splice(r, 1);
  }
  t.next = null, t.prev = null, t.parent = null;
}
function sIn(t, e) {
  let r = e.prev = t.prev;
  r && (r.next = e);
  let n = e.next = t.next;
  n && (n.prev = e);
  let i = e.parent = t.parent;
  if (i) {
    let s = i.children;
    s[s.lastIndexOf(t)] = e, t.parent = null;
  }
}
function aIn(t, e) {
  if (Og(e), e.next = null, e.parent = t, t.children.push(e) > 1) {
    let r = t.children[t.children.length - 2];
    r.next = e, e.prev = r;
  } else e.prev = null;
}
function oIn(t, e) {
  Og(e);
  let {
      parent: r
    } = t,
    n = t.next;
  if (e.next = n, e.prev = t, t.next = e, e.parent = r, n) {
    if (n.prev = e, r) {
      let i = r.children;
      i.splice(i.lastIndexOf(n), 0, e);
    }
  } else r && r.children.push(e);
}
function cIn(t, e) {
  if (Og(e), e.parent = t, e.prev = null, t.children.unshift(e) !== 1) {
    let r = t.children[1];
    r.prev = e, e.next = r;
  } else e.next = null;
}
function uIn(t, e) {
  Og(e);
  let {
    parent: r
  } = t;
  if (r) {
    let n = r.children;
    n.splice(n.indexOf(t), 0, e);
  }
  t.prev && (t.prev.next = e), e.parent = r, e.prev = t.prev, e.next = t, t.prev = e;
}
function MS(t, e, r = !0, n = 1 / 0) {
  return TK(t, Array.isArray(e) ? e : [e], r, n);
}
function TK(t, e, r, n) {
  let i = [],
    s = [Array.isArray(e) ? e : [e]],
    a = [0];
  for (;;) {
    if (a[0] >= s[0].length) {
      if (a.length === 1) return i;
      s.shift(), a.shift();
      continue;
    }
    let o = s[0][a[0]++];
    if (t(o) && (i.push(o), --n <= 0)) return i;
    r && Ki(o) && o.children.length > 0 && (a.unshift(0), s.unshift(o.children));
  }
}
function xIn(t, e) {
  return e.find(t);
}
function RK(t, e, r = !0) {
  let n = Array.isArray(e) ? e : [e];
  for (let i = 0; i < n.length; i++) {
    let s = n[i];
    if (jt(s) && t(s)) return s;
    if (r && Ki(s) && s.children.length > 0) {
      let a = RK(t, s.children, !0);
      if (a) return a;
    }
  }
  return null;
}
function oNt(t, e) {
  return (Array.isArray(e) ? e : [e]).some(r => jt(r) && t(r) || Ki(r) && oNt(t, r.children));
}
function lIn(t, e) {
  let r = [],
    n = [Array.isArray(e) ? e : [e]],
    i = [0];
  for (;;) {
    if (i[0] >= n[0].length) {
      if (n.length === 1) return r;
      n.shift(), i.shift();
      continue;
    }
    let s = n[0][i[0]++];
    jt(s) && t(s) && r.push(s), Ki(s) && s.children.length > 0 && (i.unshift(0), n.unshift(s.children));
  }
}
var NK = {
  tag_name(t) {
    return typeof t == "function" ? e => jt(e) && t(e.name) : t === "*" ? jt : e => jt(e) && e.name === t;
  },
  tag_type(t) {
    return typeof t == "function" ? e => t(e.type) : e => e.type === t;
  },
  tag_contains(t) {
    return typeof t == "function" ? e => hx(e) && t(e.data) : e => hx(e) && e.data === t;
  }
};
function sRe(t, e) {
  return typeof e == "function" ? r => jt(r) && e(r.attribs[t]) : r => jt(r) && r.attribs[t] === e;
}
function dIn(t, e) {
  return r => t(r) || e(r);
}
function cNt(t) {
  let e = Object.keys(t).map(r => {
    let n = t[r];
    return Object.prototype.hasOwnProperty.call(NK, r) ? NK[r](n) : sRe(r, n);
  });
  return e.length === 0 ? null : e.reduce(dIn);
}
function fIn(t, e) {
  let r = cNt(t);
  return r ? r(e) : !0;
}
function pIn(t, e, r, n = 1 / 0) {
  let i = cNt(t);
  return i ? MS(i, e, r, n) : [];
}
function hIn(t, e, r = !0) {
  return Array.isArray(e) || (e = [e]), RK(sRe("id", t), e, r);
}
function v3(t, e, r = !0, n = 1 / 0) {
  return MS(NK.tag_name(t), e, r, n);
}
function mIn(t, e, r = !0, n = 1 / 0) {
  return MS(sRe("class", t), e, r, n);
}
function gIn(t, e, r = !0, n = 1 / 0) {
  return MS(NK.tag_type(t), e, r, n);
}
function yIn(t) {
  let e = t.length;
  for (; --e >= 0;) {
    let r = t[e];
    if (e > 0 && t.lastIndexOf(r, e - 1) >= 0) {
      t.splice(e, 1);
      continue;
    }
    for (let n = r.parent; n; n = n.parent) if (t.includes(n)) {
      t.splice(e, 1);
      break;
    }
  }
  return t;
}
var Gd;
(function (t) {
  t[t.DISCONNECTED = 1] = "DISCONNECTED", t[t.PRECEDING = 2] = "PRECEDING", t[t.FOLLOWING = 4] = "FOLLOWING", t[t.CONTAINS = 8] = "CONTAINS", t[t.CONTAINED_BY = 16] = "CONTAINED_BY";
})(Gd || (Gd = {}));
function uNt(t, e) {
  let r = [],
    n = [];
  if (t === e) return 0;
  let i = Ki(t) ? t : t.parent;
  for (; i;) r.unshift(i), i = i.parent;
  for (i = Ki(e) ? e : e.parent; i;) n.unshift(i), i = i.parent;
  let s = Math.min(r.length, n.length),
    a = 0;
  for (; a < s && r[a] === n[a];) a++;
  if (a === 0) return Gd.DISCONNECTED;
  let o = r[a - 1],
    c = o.children,
    u = r[a],
    x = n[a];
  return c.indexOf(u) > c.indexOf(x) ? o === e ? Gd.FOLLOWING | Gd.CONTAINED_BY : Gd.FOLLOWING : o === t ? Gd.PRECEDING | Gd.CONTAINS : Gd.PRECEDING;
}
function i7(t) {
  return t = t.filter((e, r, n) => !n.includes(e, r + 1)), t.sort((e, r) => {
    let n = uNt(e, r);
    return n & Gd.PRECEDING ? -1 : n & Gd.FOLLOWING ? 1 : 0;
  }), t;
}
function aRe(t) {
  let e = DK(vIn, t);
  return e ? e.name === "feed" ? bIn(e) : AIn(e) : null;
}
function bIn(t) {
  var e;
  let r = t.children,
    n = {
      type: "atom",
      items: v3("entry", r).map(a => {
        var o;
        let {
            children: c
          } = a,
          u = {
            media: xNt(c)
          };
        mx(u, "id", "id", c), mx(u, "title", "title", c);
        let x = (o = DK("link", c)) === null || o === void 0 ? void 0 : o.attribs.href;
        x && (u.link = x);
        let l = s7("summary", c) || s7("content", c);
        l && (u.description = l);
        let d = s7("updated", c);
        return d && (u.pubDate = new Date(d)), u;
      })
    };
  mx(n, "id", "id", r), mx(n, "title", "title", r);
  let i = (e = DK("link", r)) === null || e === void 0 ? void 0 : e.attribs.href;
  i && (n.link = i), mx(n, "description", "subtitle", r);
  let s = s7("updated", r);
  return s && (n.updated = new Date(s)), mx(n, "author", "email", r, !0), n;
}
function AIn(t) {
  var e, r;
  let n = (r = (e = DK("channel", t.children)) === null || e === void 0 ? void 0 : e.children) !== null && r !== void 0 ? r : [],
    i = {
      type: t.name.substr(0, 3),
      id: "",
      items: v3("item", t.children).map(a => {
        let {
            children: o
          } = a,
          c = {
            media: xNt(o)
          };
        mx(c, "id", "guid", o), mx(c, "title", "title", o), mx(c, "link", "link", o), mx(c, "description", "description", o);
        let u = s7("pubDate", o) || s7("dc:date", o);
        return u && (c.pubDate = new Date(u)), c;
      })
    };
  mx(i, "title", "title", n), mx(i, "link", "link", n), mx(i, "description", "description", n);
  let s = s7("lastBuildDate", n);
  return s && (i.updated = new Date(s)), mx(i, "author", "managingEditor", n, !0), i;
}
var _In = ["url", "type", "lang"];
var EIn = ["fileSize", "bitrate", "framerate", "samplingrate", "channels", "duration", "height", "width"];
function xNt(t) {
  return v3("media:content", t).map(e => {
    let {
        attribs: r
      } = e,
      n = {
        medium: r.medium,
        isDefault: !!r.isDefault
      };
    for (let i of _In) r[i] && (n[i] = r[i]);
    for (let i of EIn) r[i] && (n[i] = parseInt(r[i], 10));
    return r.expression && (n.expression = r.expression), n;
  });
}
function DK(t, e) {
  return v3(t, e, !0, 1)[0];
}
function s7(t, e, r = !1) {
  return Pg(v3(t, e, r, 1)).trim();
}
function mx(t, e, r, n, i = !1) {
  let s = s7(r, n, i);
  s && (t[e] = s);
}
function vIn(t) {
  return t === "rss" || t === "feed" || t === "rdf:RDF";
}
function dNt(t, e, r) {
  return t ? t(e ?? t._root.children, null, void 0, r).toString() : "";
}
function IIn(t, e) {
  return !e && typeof t == "object" && t != null && !("length" in t) && !("type" in t);
}
function oRe(t, e) {
  let r = IIn(t) ? (e = t, void 0) : t,
    n = {
      ...sO,
      ...(this === null || this === void 0 ? void 0 : this._options),
      ...aO(e ?? {})
    };
  return dNt(this, r, n);
}
function cRe(t) {
  let e = {
    ...this._options,
    xmlMode: !0
  };
  return dNt(this, t, e);
}
function kg(t) {
  let e = t || (this ? this.root() : []),
    r = "";
  for (let n = 0; n < e.length; n++) r += Pg(e[n]);
  return r;
}
function SIn(t, e, r = typeof e == "boolean" ? e : !1) {
  if (!t || typeof t != "string") return null;
  typeof e == "boolean" && (r = e);
  let n = this.load(t, sO, !1);
  return r || n("script").remove(), n.root()[0].children.slice();
}
function wIn() {
  return this(this._root);
}
function uRe(t, e) {
  if (e === t) return !1;
  let r = e;
  for (; r && r !== r.parent;) if (r = r.parent, r === t) return !0;
  return !1;
}
function CIn(t, e) {
  if (!lNt(t) || !lNt(e)) return;
  let r = t.length,
    n = +e.length;
  for (let i = 0; i < n; i++) t[r++] = e[i];
  return t.length = r, t;
}
function lNt(t) {
  if (Array.isArray(t)) return !0;
  if (typeof t != "object" || !Object.prototype.hasOwnProperty.call(t, "length") || typeof t.length != "number" || t.length < 0) return !1;
  for (let e = 0; e < t.length; e++) if (!(e in t)) return !1;
  return !0;
}
var fRe = {};
ui(fRe, {
  addClass: () => ANt,
  attr: () => RIn,
  data: () => DIn,
  hasClass: () => kIn,
  prop: () => NIn,
  removeAttr: () => OIn,
  removeClass: () => _Nt,
  toggleClass: () => ENt,
  val: () => PIn
});
function ml(t) {
  return t.cheerio != null;
}
function fNt(t) {
  return t.replace(/[_.-](\w|$)/g, (e, r) => r.toUpperCase());
}
function pNt(t) {
  return t.replace(/[A-Z]/g, "-$&").toLowerCase();
}
function cs(t, e) {
  let r = t.length;
  for (let n = 0; n < r; n++) e(t[n], n);
  return t;
}
function PK(t) {
  let e = "length" in t ? Array.prototype.map.call(t, n => xO(n, !0)) : [xO(t, !0)],
    r = new hl(e);
  return e.forEach(n => {
    n.parent = r;
  }), e;
}
var I3;
(function (t) {
  t[t.LowerA = 97] = "LowerA", t[t.LowerZ = 122] = "LowerZ", t[t.UpperA = 65] = "UpperA", t[t.UpperZ = 90] = "UpperZ", t[t.Exclamation = 33] = "Exclamation";
})(I3 || (I3 = {}));
function pO(t) {
  let e = t.indexOf("<");
  if (e < 0 || e > t.length - 3) return !1;
  let r = t.charCodeAt(e + 1);
  return (r >= I3.LowerA && r <= I3.LowerZ || r >= I3.UpperA && r <= I3.UpperZ || r === I3.Exclamation) && t.includes(">", e + 2);
}
var LS = Object.prototype.hasOwnProperty;
var hO = /\s+/;
var xRe = "data-";
var hNt = {
  null: null,
  true: !0,
  false: !1
};
var dRe = /^(?:autofocus|autoplay|async|checked|controls|defer|disabled|hidden|loop|multiple|open|readonly|required|scoped|selected)$/i;
var TIn = /^{[^]*}$|^\[[^]*]$/;
function OK(t, e, r) {
  var n;
  if (!(!t || !jt(t))) {
    if ((n = t.attribs) !== null && n !== void 0 || (t.attribs = {}), !e) return t.attribs;
    if (LS.call(t.attribs, e)) return !r && dRe.test(e) ? e : t.attribs[e];
    if (t.name === "option" && e === "value") return kg(t.children);
    if (t.name === "input" && (t.attribs.type === "radio" || t.attribs.type === "checkbox") && e === "value") return "on";
  }
}
function US(t, e, r) {
  r === null ? bNt(t, e) : t.attribs[e] = `${r}`;
}
function RIn(t, e) {
  if (typeof t == "object" || e !== void 0) {
    if (typeof e == "function") {
      if (typeof t != "string") throw new Error("Bad combination of arguments.");
      return cs(this, (r, n) => {
        jt(r) && US(r, t, e.call(r, n, r.attribs[t]));
      });
    }
    return cs(this, r => {
      jt(r) && (typeof t == "object" ? Object.keys(t).forEach(n => {
        let i = t[n];
        US(r, n, i);
      }) : US(r, t, e));
    });
  }
  return arguments.length > 1 ? this : OK(this[0], t, this.options.xmlMode);
}
function mNt(t, e, r) {
  return e in t ? t[e] : !r && dRe.test(e) ? OK(t, e, !1) !== void 0 : OK(t, e, r);
}
function lRe(t, e, r, n) {
  e in t ? t[e] = r : US(t, e, !n && dRe.test(e) ? r ? "" : null : `${r}`);
}
function NIn(t, e) {
  var r;
  if (typeof t == "string" && e === void 0) {
    let n = this[0];
    if (!n || !jt(n)) return;
    switch (t) {
      case "style":
        {
          let i = this.css(),
            s = Object.keys(i);
          return s.forEach((a, o) => {
            i[o] = a;
          }), i.length = s.length, i;
        }
      case "tagName":
      case "nodeName":
        return n.name.toUpperCase();
      case "href":
      case "src":
        {
          let i = (r = n.attribs) === null || r === void 0 ? void 0 : r[t];
          return typeof URL < "u" && (t === "href" && (n.tagName === "a" || n.name === "link") || t === "src" && (n.tagName === "img" || n.tagName === "iframe" || n.tagName === "audio" || n.tagName === "video" || n.tagName === "source")) && i !== void 0 && this.options.baseURI ? new URL(i, this.options.baseURI).href : i;
        }
      case "innerText":
        return fO(n);
      case "textContent":
        return Pg(n);
      case "outerHTML":
        return this.clone().wrap("<container />").parent().html();
      case "innerHTML":
        return this.html();
      default:
        return mNt(n, t, this.options.xmlMode);
    }
  }
  if (typeof t == "object" || e !== void 0) {
    if (typeof e == "function") {
      if (typeof t == "object") throw new Error("Bad combination of arguments.");
      return cs(this, (n, i) => {
        jt(n) && lRe(n, t, e.call(n, i, mNt(n, t, this.options.xmlMode)), this.options.xmlMode);
      });
    }
    return cs(this, n => {
      jt(n) && (typeof t == "object" ? Object.keys(t).forEach(i => {
        let s = t[i];
        lRe(n, i, s, this.options.xmlMode);
      }) : lRe(n, t, e, this.options.xmlMode));
    });
  }
}
function gNt(t, e, r) {
  var n;
  let i = t;
  (n = i.data) !== null && n !== void 0 || (i.data = {}), typeof e == "object" ? Object.assign(i.data, e) : typeof e == "string" && r !== void 0 && (i.data[e] = r);
}
function yNt(t, e) {
  let r, n, i;
  e == null ? (r = Object.keys(t.attribs).filter(s => s.startsWith(xRe)), n = r.map(s => fNt(s.slice(xRe.length)))) : (r = [xRe + pNt(e)], n = [e]);
  for (let s = 0; s < r.length; ++s) {
    let a = r[s],
      o = n[s];
    if (LS.call(t.attribs, a) && !LS.call(t.data, o)) {
      if (i = t.attribs[a], LS.call(hNt, i)) i = hNt[i];else if (i === String(Number(i))) i = Number(i);else if (TIn.test(i)) try {
        i = JSON.parse(i);
      } catch {}
      t.data[o] = i;
    }
  }
  return e == null ? t.data : i;
}
function DIn(t, e) {
  var r;
  let n = this[0];
  if (!n || !jt(n)) return;
  let i = n;
  return (r = i.data) !== null && r !== void 0 || (i.data = {}), t ? typeof t == "object" || e !== void 0 ? (cs(this, s => {
    jt(s) && (typeof t == "object" ? gNt(s, t) : gNt(s, t, e));
  }), this) : LS.call(i.data, t) ? i.data[t] : yNt(i, t) : yNt(i);
}
function PIn(t) {
  let e = arguments.length === 0,
    r = this[0];
  if (!r || !jt(r)) return e ? void 0 : this;
  switch (r.name) {
    case "textarea":
      return this.text(t);
    case "select":
      {
        let n = this.find("option:selected");
        if (!e) {
          if (this.attr("multiple") == null && typeof t == "object") return this;
          this.find("option").removeAttr("selected");
          let i = typeof t != "object" ? [t] : t;
          for (let s = 0; s < i.length; s++) this.find(`option[value="${i[s]}"]`).attr("selected", "");
          return this;
        }
        return this.attr("multiple") ? n.toArray().map(i => kg(i.children)) : n.attr("value");
      }
    case "input":
    case "option":
      return e ? this.attr("value") : this.attr("value", t);
  }
}
function bNt(t, e) {
  !t.attribs || !LS.call(t.attribs, e) || delete t.attribs[e];
}
function kK(t) {
  return t ? t.trim().split(hO) : [];
}
function OIn(t) {
  let e = kK(t);
  for (let r = 0; r < e.length; r++) cs(this, n => {
    jt(n) && bNt(n, e[r]);
  });
  return this;
}
function kIn(t) {
  return this.toArray().some(e => {
    let r = jt(e) && e.attribs.class,
      n = -1;
    if (r && t.length) for (; (n = r.indexOf(t, n + 1)) > -1;) {
      let i = n + t.length;
      if ((n === 0 || hO.test(r[n - 1])) && (i === r.length || hO.test(r[i]))) return !0;
    }
    return !1;
  });
}
function ANt(t) {
  if (typeof t == "function") return cs(this, (n, i) => {
    if (jt(n)) {
      let s = n.attribs.class || "";
      ANt.call([n], t.call(n, i, s));
    }
  });
  if (!t || typeof t != "string") return this;
  let e = t.split(hO),
    r = this.length;
  for (let n = 0; n < r; n++) {
    let i = this[n];
    if (!jt(i)) continue;
    let s = OK(i, "class", !1);
    if (!s) US(i, "class", e.join(" ").trim());else {
      let a = ` ${s} `;
      for (let o = 0; o < e.length; o++) {
        let c = `${e[o]} `;
        a.includes(` ${c}`) || (a += c);
      }
      US(i, "class", a.trim());
    }
  }
  return this;
}
function _Nt(t) {
  if (typeof t == "function") return cs(this, (i, s) => {
    jt(i) && _Nt.call([i], t.call(i, s, i.attribs.class || ""));
  });
  let e = kK(t),
    r = e.length,
    n = arguments.length === 0;
  return cs(this, i => {
    if (jt(i)) if (n) i.attribs.class = "";else {
      let s = kK(i.attribs.class),
        a = !1;
      for (let o = 0; o < r; o++) {
        let c = s.indexOf(e[o]);
        c >= 0 && (s.splice(c, 1), a = !0, o--);
      }
      a && (i.attribs.class = s.join(" "));
    }
  });
}
function ENt(t, e) {
  if (typeof t == "function") return cs(this, (a, o) => {
    jt(a) && ENt.call([a], t.call(a, o, a.attribs.class || "", e), e);
  });
  if (!t || typeof t != "string") return this;
  let r = t.split(hO),
    n = r.length,
    i = typeof e == "boolean" ? e ? 1 : -1 : 0,
    s = this.length;
  for (let a = 0; a < s; a++) {
    let o = this[a];
    if (!jt(o)) continue;
    let c = kK(o.attribs.class);
    for (let u = 0; u < n; u++) {
      let x = c.indexOf(r[u]);
      i >= 0 && x < 0 ? c.push(r[u]) : i <= 0 && x >= 0 && c.splice(x, 1);
    }
    o.attribs.class = c.join(" ");
  }
  return this;
}
var MRe = {};
ui(MRe, {
  add: () => j5n,
  addBack: () => H5n,
  children: () => w5n,
  closest: () => y5n,
  contents: () => C5n,
  each: () => T5n,
  end: () => q5n,
  eq: () => M5n,
  filter: () => N5n,
  filterArray: () => BRe,
  find: () => p5n,
  first: () => k5n,
  get: () => L5n,
  has: () => O5n,
  index: () => $5n,
  is: () => D5n,
  last: () => B5n,
  map: () => R5n,
  next: () => b5n,
  nextAll: () => A5n,
  nextUntil: () => _5n,
  not: () => P5n,
  parent: () => h5n,
  parents: () => m5n,
  parentsUntil: () => g5n,
  prev: () => E5n,
  prevAll: () => v5n,
  prevUntil: () => I5n,
  siblings: () => S5n,
  slice: () => F5n,
  toArray: () => U5n
});
var yx = He(jS(), 1);
var Ep = He(jS(), 1);
var Mg = He(c7(), 1);
var su = He(jS(), 1);
var LNt = new Map([[su.SelectorType.Universal, 50], [su.SelectorType.Tag, 30], [su.SelectorType.Attribute, 1], [su.SelectorType.Pseudo, 0]]);
function gO(t) {
  return !LNt.has(t.type);
}
var KIn = new Map([[su.AttributeAction.Exists, 10], [su.AttributeAction.Equals, 8], [su.AttributeAction.Not, 7], [su.AttributeAction.Start, 6], [su.AttributeAction.End, 6], [su.AttributeAction.Any, 5]]);
function hRe(t) {
  let e = t.map(UNt);
  for (let r = 1; r < t.length; r++) {
    let n = e[r];
    if (!(n < 0)) for (let i = r - 1; i >= 0 && n < e[i]; i--) {
      let s = t[i + 1];
      t[i + 1] = t[i], t[i] = s, e[i + 1] = e[i], e[i] = n;
    }
  }
}
function UNt(t) {
  var e, r;
  let n = (e = LNt.get(t.type)) !== null && e !== void 0 ? e : -1;
  return t.type === su.SelectorType.Attribute ? (n = (r = KIn.get(t.action)) !== null && r !== void 0 ? r : 4, t.action === su.AttributeAction.Equals && t.name === "id" && (n = 9), t.ignoreCase && (n >>= 1)) : t.type === su.SelectorType.Pseudo && (t.data ? t.name === "has" || t.name === "contains" ? n = 0 : Array.isArray(t.data) ? (n = Math.min(...t.data.map(i => Math.min(...i.map(UNt)))), n < 0 && (n = 0)) : n = 2 : n = 3), n;
}
var yO = He(c7(), 1);
var WIn = /[-[\]{}()*+?.,\\^$|#\s]/g;
function $Nt(t) {
  return t.replace(WIn, "\\$&");
}
var JIn = new Set(["accept", "accept-charset", "align", "alink", "axis", "bgcolor", "charset", "checked", "clear", "codetype", "color", "compact", "declare", "defer", "dir", "direction", "disabled", "enctype", "face", "frame", "hreflang", "http-equiv", "lang", "language", "link", "media", "method", "multiple", "nohref", "noresize", "noshade", "nowrap", "readonly", "rel", "rev", "rules", "scope", "scrolling", "selected", "shape", "target", "text", "type", "valign", "valuetype", "vlink"]);
function S3(t, e) {
  return typeof t.ignoreCase == "boolean" ? t.ignoreCase : t.ignoreCase === "quirks" ? !!e.quirksMode : !e.xmlMode && JIn.has(t.name);
}
var FNt = {
  equals(t, e, r) {
    let {
        adapter: n
      } = r,
      {
        name: i
      } = e,
      {
        value: s
      } = e;
    return S3(e, r) ? (s = s.toLowerCase(), a => {
      let o = n.getAttributeValue(a, i);
      return o != null && o.length === s.length && o.toLowerCase() === s && t(a);
    }) : a => n.getAttributeValue(a, i) === s && t(a);
  },
  hyphen(t, e, r) {
    let {
        adapter: n
      } = r,
      {
        name: i
      } = e,
      {
        value: s
      } = e,
      a = s.length;
    return S3(e, r) ? (s = s.toLowerCase(), function (c) {
      let u = n.getAttributeValue(c, i);
      return u != null && (u.length === a || u.charAt(a) === "-") && u.substr(0, a).toLowerCase() === s && t(c);
    }) : function (c) {
      let u = n.getAttributeValue(c, i);
      return u != null && (u.length === a || u.charAt(a) === "-") && u.substr(0, a) === s && t(c);
    };
  },
  element(t, e, r) {
    let {
        adapter: n
      } = r,
      {
        name: i,
        value: s
      } = e;
    if (/\s/.test(s)) return yO.default.falseFunc;
    let a = new RegExp(`(?:^|\\s)${$Nt(s)}(?:$|\\s)`, S3(e, r) ? "i" : "");
    return function (c) {
      let u = n.getAttributeValue(c, i);
      return u != null && u.length >= s.length && a.test(u) && t(c);
    };
  },
  exists(t, {
    name: e
  }, {
    adapter: r
  }) {
    return n => r.hasAttrib(n, e) && t(n);
  },
  start(t, e, r) {
    let {
        adapter: n
      } = r,
      {
        name: i
      } = e,
      {
        value: s
      } = e,
      a = s.length;
    return a === 0 ? yO.default.falseFunc : S3(e, r) ? (s = s.toLowerCase(), o => {
      let c = n.getAttributeValue(o, i);
      return c != null && c.length >= a && c.substr(0, a).toLowerCase() === s && t(o);
    }) : o => {
      var c;
      return !!(!((c = n.getAttributeValue(o, i)) === null || c === void 0) && c.startsWith(s)) && t(o);
    };
  },
  end(t, e, r) {
    let {
        adapter: n
      } = r,
      {
        name: i
      } = e,
      {
        value: s
      } = e,
      a = -s.length;
    return a === 0 ? yO.default.falseFunc : S3(e, r) ? (s = s.toLowerCase(), o => {
      var c;
      return ((c = n.getAttributeValue(o, i)) === null || c === void 0 ? void 0 : c.substr(a).toLowerCase()) === s && t(o);
    }) : o => {
      var c;
      return !!(!((c = n.getAttributeValue(o, i)) === null || c === void 0) && c.endsWith(s)) && t(o);
    };
  },
  any(t, e, r) {
    let {
        adapter: n
      } = r,
      {
        name: i,
        value: s
      } = e;
    if (s === "") return yO.default.falseFunc;
    if (S3(e, r)) {
      let a = new RegExp($Nt(s), "i");
      return function (c) {
        let u = n.getAttributeValue(c, i);
        return u != null && u.length >= s.length && a.test(u) && t(c);
      };
    }
    return a => {
      var o;
      return !!(!((o = n.getAttributeValue(a, i)) === null || o === void 0) && o.includes(s)) && t(a);
    };
  },
  not(t, e, r) {
    let {
        adapter: n
      } = r,
      {
        name: i
      } = e,
      {
        value: s
      } = e;
    return s === "" ? a => !!n.getAttributeValue(a, i) && t(a) : S3(e, r) ? (s = s.toLowerCase(), a => {
      let o = n.getAttributeValue(a, i);
      return (o == null || o.length !== s.length || o.toLowerCase() !== s) && t(a);
    }) : a => n.getAttributeValue(a, i) !== s && t(a);
  }
};
var VNt = He(jS(), 1);
var XIn = new Set([9, 10, 12, 13, 32]);
var qNt = 48;
var ZIn = 57;
function jNt(t) {
  if (t = t.trim().toLowerCase(), t === "even") return [2, 0];
  if (t === "odd") return [2, 1];
  let e = 0,
    r = 0,
    n = s(),
    i = a();
  if (e < t.length && t.charAt(e) === "n" && (e++, r = n * (i ?? 1), o(), e < t.length ? (n = s(), o(), i = a()) : n = i = 0), i === null || e < t.length) throw new Error(`n-th rule couldn't be parsed ('${t}')`);
  return [r, n * i];
  function s() {
    return t.charAt(e) === "-" ? (e++, -1) : (t.charAt(e) === "+" && e++, 1);
  }
  function a() {
    let c = e,
      u = 0;
    for (; e < t.length && t.charCodeAt(e) >= qNt && t.charCodeAt(e) <= ZIn;) u = u * 10 + (t.charCodeAt(e) - qNt), e++;
    return e === c ? null : u;
  }
  function o() {
    for (; e < t.length && XIn.has(t.charCodeAt(e));) e++;
  }
}
var mRe = He(c7(), 1);
function HNt(t) {
  let e = t[0],
    r = t[1] - 1;
  if (r < 0 && e <= 0) return mRe.default.falseFunc;
  if (e === -1) return s => s <= r;
  if (e === 0) return s => s === r;
  if (e === 1) return r < 0 ? mRe.default.trueFunc : s => s >= r;
  let n = Math.abs(e),
    i = (r % n + n) % n;
  return e > 1 ? s => s >= r && s % n === i : s => s <= r && s % n === i;
}
function HS(t) {
  return HNt(jNt(t));
}
var gx = He(c7(), 1);
function LK(t, e) {
  return r => {
    let n = e.getParent(r);
    return n != null && e.isTag(n) && t(r);
  };
}
var VS = {
  contains(t, e, {
    adapter: r
  }) {
    return function (i) {
      return t(i) && r.getText(i).includes(e);
    };
  },
  icontains(t, e, {
    adapter: r
  }) {
    let n = e.toLowerCase();
    return function (s) {
      return t(s) && r.getText(s).toLowerCase().includes(n);
    };
  },
  "nth-child"(t, e, {
    adapter: r,
    equals: n
  }) {
    let i = HS(e);
    return i === gx.default.falseFunc ? gx.default.falseFunc : i === gx.default.trueFunc ? LK(t, r) : function (a) {
      let o = r.getSiblings(a),
        c = 0;
      for (let u = 0; u < o.length && !n(a, o[u]); u++) r.isTag(o[u]) && c++;
      return i(c) && t(a);
    };
  },
  "nth-last-child"(t, e, {
    adapter: r,
    equals: n
  }) {
    let i = HS(e);
    return i === gx.default.falseFunc ? gx.default.falseFunc : i === gx.default.trueFunc ? LK(t, r) : function (a) {
      let o = r.getSiblings(a),
        c = 0;
      for (let u = o.length - 1; u >= 0 && !n(a, o[u]); u--) r.isTag(o[u]) && c++;
      return i(c) && t(a);
    };
  },
  "nth-of-type"(t, e, {
    adapter: r,
    equals: n
  }) {
    let i = HS(e);
    return i === gx.default.falseFunc ? gx.default.falseFunc : i === gx.default.trueFunc ? LK(t, r) : function (a) {
      let o = r.getSiblings(a),
        c = 0;
      for (let u = 0; u < o.length; u++) {
        let x = o[u];
        if (n(a, x)) break;
        r.isTag(x) && r.getName(x) === r.getName(a) && c++;
      }
      return i(c) && t(a);
    };
  },
  "nth-last-of-type"(t, e, {
    adapter: r,
    equals: n
  }) {
    let i = HS(e);
    return i === gx.default.falseFunc ? gx.default.falseFunc : i === gx.default.trueFunc ? LK(t, r) : function (a) {
      let o = r.getSiblings(a),
        c = 0;
      for (let u = o.length - 1; u >= 0; u--) {
        let x = o[u];
        if (n(a, x)) break;
        r.isTag(x) && r.getName(x) === r.getName(a) && c++;
      }
      return i(c) && t(a);
    };
  },
  root(t, e, {
    adapter: r
  }) {
    return n => {
      let i = r.getParent(n);
      return (i == null || !r.isTag(i)) && t(n);
    };
  },
  scope(t, e, r, n) {
    let {
      equals: i
    } = r;
    return !n || n.length === 0 ? VS.root(t, e, r) : n.length === 1 ? s => i(n[0], s) && t(s) : s => n.includes(s) && t(s);
  },
  hover: gRe("isHovered"),
  visited: gRe("isVisited"),
  active: gRe("isActive")
};
function gRe(t) {
  return function (r, n, {
    adapter: i
  }) {
    let s = i[t];
    return typeof s != "function" ? gx.default.falseFunc : function (o) {
      return s(o) && r(o);
    };
  };
}
var bO = {
  empty(t, {
    adapter: e
  }) {
    return !e.getChildren(t).some(r => e.isTag(r) || e.getText(r) !== "");
  },
  "first-child"(t, {
    adapter: e,
    equals: r
  }) {
    if (e.prevElementSibling) return e.prevElementSibling(t) == null;
    let n = e.getSiblings(t).find(i => e.isTag(i));
    return n != null && r(t, n);
  },
  "last-child"(t, {
    adapter: e,
    equals: r
  }) {
    let n = e.getSiblings(t);
    for (let i = n.length - 1; i >= 0; i--) {
      if (r(t, n[i])) return !0;
      if (e.isTag(n[i])) break;
    }
    return !1;
  },
  "first-of-type"(t, {
    adapter: e,
    equals: r
  }) {
    let n = e.getSiblings(t),
      i = e.getName(t);
    for (let s = 0; s < n.length; s++) {
      let a = n[s];
      if (r(t, a)) return !0;
      if (e.isTag(a) && e.getName(a) === i) break;
    }
    return !1;
  },
  "last-of-type"(t, {
    adapter: e,
    equals: r
  }) {
    let n = e.getSiblings(t),
      i = e.getName(t);
    for (let s = n.length - 1; s >= 0; s--) {
      let a = n[s];
      if (r(t, a)) return !0;
      if (e.isTag(a) && e.getName(a) === i) break;
    }
    return !1;
  },
  "only-of-type"(t, {
    adapter: e,
    equals: r
  }) {
    let n = e.getName(t);
    return e.getSiblings(t).every(i => r(t, i) || !e.isTag(i) || e.getName(i) !== n);
  },
  "only-child"(t, {
    adapter: e,
    equals: r
  }) {
    return e.getSiblings(t).every(n => r(t, n) || !e.isTag(n));
  }
};
function yRe(t, e, r, n) {
  if (r === null) {
    if (t.length > n) throw new Error(`Pseudo-class :${e} requires an argument`);
  } else if (t.length === n) throw new Error(`Pseudo-class :${e} doesn't have any arguments`);
}
var UK = {
  "any-link": ":is(a, area, link)[href]",
  link: ":any-link:not(:visited)",
  disabled: `:is(
        :is(button, input, select, textarea, optgroup, option)[disabled],
        optgroup[disabled] > option,
        fieldset[disabled]:not(fieldset[disabled] legend:first-of-type *)
    )`,
  enabled: ":not(:disabled)",
  checked: ":is(:is(input[type=radio], input[type=checkbox])[checked], option:selected)",
  required: ":is(input, select, textarea)[required]",
  optional: ":is(input, select, textarea):not([required])",
  selected: "option:is([selected], select:not([multiple]):not(:has(> option[selected])) > :first-of-type)",
  checkbox: "[type=checkbox]",
  file: "[type=file]",
  password: "[type=password]",
  radio: "[type=radio]",
  reset: "[type=reset]",
  image: "[type=image]",
  submit: "[type=submit]",
  parent: ":not(:empty)",
  header: ":is(h1, h2, h3, h4, h5, h6)",
  button: ":is(button, input[type=button])",
  input: ":is(input, textarea, select, button)",
  text: "input:is(:not([type!='']), [type=text])"
};
var Qd = He(c7(), 1);
var _Re = {};
function ERe(t, e) {
  return t === Qd.default.falseFunc ? Qd.default.falseFunc : r => e.isTag(r) && t(r);
}
function vRe(t, e) {
  let r = e.getSiblings(t);
  if (r.length <= 1) return [];
  let n = r.indexOf(t);
  return n < 0 || n === r.length - 1 ? [] : r.slice(n + 1).filter(e.isTag);
}
function ARe(t) {
  return {
    xmlMode: !!t.xmlMode,
    lowerCaseAttributeNames: !!t.lowerCaseAttributeNames,
    lowerCaseTags: !!t.lowerCaseTags,
    quirksMode: !!t.quirksMode,
    cacheResults: !!t.cacheResults,
    pseudos: t.pseudos,
    adapter: t.adapter,
    equals: t.equals
  };
}
var bRe = (t, e, r, n, i) => {
  let s = i(e, ARe(r), n);
  return s === Qd.default.trueFunc ? t : s === Qd.default.falseFunc ? Qd.default.falseFunc : a => s(a) && t(a);
};
var $K = {
  is: bRe,
  matches: bRe,
  where: bRe,
  not(t, e, r, n, i) {
    let s = i(e, ARe(r), n);
    return s === Qd.default.falseFunc ? t : s === Qd.default.trueFunc ? Qd.default.falseFunc : a => !s(a) && t(a);
  },
  has(t, e, r, n, i) {
    let {
        adapter: s
      } = r,
      a = ARe(r);
    a.relativeSelector = !0;
    let o = e.some(x => x.some(gO)) ? [_Re] : void 0,
      c = i(e, a, o);
    if (c === Qd.default.falseFunc) return Qd.default.falseFunc;
    let u = ERe(c, s);
    if (o && c !== Qd.default.trueFunc) {
      let {
        shouldTestNextSiblings: x = !1
      } = c;
      return l => {
        if (!t(l)) return !1;
        o[0] = l;
        let d = s.getChildren(l),
          f = x ? [...d, ...vRe(l, s)] : d;
        return s.existsOne(u, f);
      };
    }
    return x => t(x) && s.existsOne(u, s.getChildren(x));
  }
};
function GNt(t, e, r, n, i) {
  var s;
  let {
    name: a,
    data: o
  } = e;
  if (Array.isArray(o)) {
    if (!(a in $K)) throw new Error(`Unknown pseudo-class :${a}(${o})`);
    return $K[a](t, o, r, n, i);
  }
  let c = (s = r.pseudos) === null || s === void 0 ? void 0 : s[a],
    u = typeof c == "string" ? c : UK[a];
  if (typeof u == "string") {
    if (o != null) throw new Error(`Pseudo ${a} doesn't have any arguments`);
    let x = (0, VNt.parse)(u);
    return $K.is(t, x, r, n, i);
  }
  if (typeof c == "function") return yRe(c, a, o, 1), x => c(x, o) && t(x);
  if (a in VS) return VS[a](t, o, r, n);
  if (a in bO) {
    let x = bO[a];
    return yRe(x, a, o, 2), l => x(l, r, o) && t(l);
  }
  throw new Error(`Unknown pseudo-class :${a}`);
}
var zd = He(jS(), 1);
function IRe(t, e) {
  let r = e.getParent(t);
  return r && e.isTag(r) ? r : null;
}
function QNt(t, e, r, n, i) {
  let {
    adapter: s,
    equals: a
  } = r;
  switch (e.type) {
    case zd.SelectorType.PseudoElement:
      throw new Error("Pseudo-elements are not supported by css-select");
    case zd.SelectorType.ColumnCombinator:
      throw new Error("Column combinators are not yet supported by css-select");
    case zd.SelectorType.Attribute:
      {
        if (e.namespace != null) throw new Error("Namespaced attributes are not yet supported by css-select");
        return (!r.xmlMode || r.lowerCaseAttributeNames) && (e.name = e.name.toLowerCase()), FNt[e.action](t, e, r);
      }
    case zd.SelectorType.Pseudo:
      return GNt(t, e, r, n, i);
    case zd.SelectorType.Tag:
      {
        if (e.namespace != null) throw new Error("Namespaced tag names are not yet supported by css-select");
        let {
          name: o
        } = e;
        return (!r.xmlMode || r.lowerCaseTags) && (o = o.toLowerCase()), function (u) {
          return s.getName(u) === o && t(u);
        };
      }
    case zd.SelectorType.Descendant:
      {
        if (r.cacheResults === !1 || typeof WeakSet > "u") return function (u) {
          let x = u;
          for (; x = IRe(x, s);) if (t(x)) return !0;
          return !1;
        };
        let o = new WeakSet();
        return function (u) {
          let x = u;
          for (; x = IRe(x, s);) if (!o.has(x)) {
            if (s.isTag(x) && t(x)) return !0;
            o.add(x);
          }
          return !1;
        };
      }
    case "_flexibleDescendant":
      return function (c) {
        let u = c;
        do if (t(u)) return !0; while (u = IRe(u, s));
        return !1;
      };
    case zd.SelectorType.Parent:
      return function (c) {
        return s.getChildren(c).some(u => s.isTag(u) && t(u));
      };
    case zd.SelectorType.Child:
      return function (c) {
        let u = s.getParent(c);
        return u != null && s.isTag(u) && t(u);
      };
    case zd.SelectorType.Sibling:
      return function (c) {
        let u = s.getSiblings(c);
        for (let x = 0; x < u.length; x++) {
          let l = u[x];
          if (a(c, l)) break;
          if (s.isTag(l) && t(l)) return !0;
        }
        return !1;
      };
    case zd.SelectorType.Adjacent:
      return s.prevElementSibling ? function (c) {
        let u = s.prevElementSibling(c);
        return u != null && t(u);
      } : function (c) {
        let u = s.getSiblings(c),
          x;
        for (let l = 0; l < u.length; l++) {
          let d = u[l];
          if (a(c, d)) break;
          s.isTag(d) && (x = d);
        }
        return !!x && t(x);
      };
    case zd.SelectorType.Universal:
      {
        if (e.namespace != null && e.namespace !== "*") throw new Error("Namespaced universal selectors are not yet supported by css-select");
        return t;
      }
  }
}
function YNt(t) {
  return t.type === Ep.SelectorType.Pseudo && (t.name === "scope" || Array.isArray(t.data) && t.data.some(e => e.some(YNt)));
}
var e5n = {
  type: Ep.SelectorType.Descendant
};
var t5n = {
  type: "_flexibleDescendant"
};
var r5n = {
  type: Ep.SelectorType.Pseudo,
  name: "scope",
  data: null
};
function n5n(t, {
  adapter: e
}, r) {
  let n = !!r?.every(i => {
    let s = e.isTag(i) && e.getParent(i);
    return i === _Re || s && e.isTag(s);
  });
  for (let i of t) {
    if (!(i.length > 0 && gO(i[0]) && i[0].type !== Ep.SelectorType.Descendant)) if (n && !i.some(YNt)) i.unshift(e5n);else continue;
    i.unshift(r5n);
  }
}
function qK(t, e, r) {
  var n;
  t.forEach(hRe), r = (n = e.context) !== null && n !== void 0 ? n : r;
  let i = Array.isArray(r),
    s = r && (Array.isArray(r) ? r : [r]);
  if (e.relativeSelector !== !1) n5n(t, e, s);else if (t.some(c => c.length > 0 && gO(c[0]))) throw new Error("Relative selectors are not allowed when the `relativeSelector` option is disabled");
  let a = !1,
    o = t.map(c => {
      if (c.length >= 2) {
        let [u, x] = c;
        u.type !== Ep.SelectorType.Pseudo || u.name !== "scope" || (i && x.type === Ep.SelectorType.Descendant ? c[1] = t5n : (x.type === Ep.SelectorType.Adjacent || x.type === Ep.SelectorType.Sibling) && (a = !0));
      }
      return i5n(c, e, s);
    }).reduce(s5n, Mg.default.falseFunc);
  return o.shouldTestNextSiblings = a, o;
}
function i5n(t, e, r) {
  var n;
  return t.reduce((i, s) => i === Mg.default.falseFunc ? Mg.default.falseFunc : QNt(i, s, e, r, qK), (n = e.rootFunc) !== null && n !== void 0 ? n : Mg.default.trueFunc);
}
function s5n(t, e) {
  return e === Mg.default.falseFunc || t === Mg.default.trueFunc ? t : t === Mg.default.falseFunc || e === Mg.default.trueFunc ? e : function (n) {
    return t(n) || e(n);
  };
}
var KNt = (t, e) => t === e;
var a5n = {
  adapter: a7,
  equals: KNt
};
function WNt(t) {
  var e, r, n, i;
  let s = t ?? a5n;
  return (e = s.adapter) !== null && e !== void 0 || (s.adapter = a7), (r = s.equals) !== null && r !== void 0 || (s.equals = (i = (n = s.adapter) === null || n === void 0 ? void 0 : n.equals) !== null && i !== void 0 ? i : KNt), s;
}
function wRe(t) {
  return function (r, n, i) {
    let s = WNt(n);
    return t(r, s, i);
  };
}
var jK = wRe(qK);
function HK(t, e, r = !1) {
  return r && (t = o5n(t, e)), Array.isArray(t) ? e.removeSubsets(t) : e.getChildren(t);
}
function o5n(t, e) {
  let r = Array.isArray(t) ? t.slice(0) : [t],
    n = r.length;
  for (let i = 0; i < n; i++) {
    let s = vRe(r[i], e);
    r.push(...s);
  }
  return r;
}
var GK = He(c7(), 1);
var c5n = new Set(["first", "last", "eq", "gt", "nth", "lt", "even", "odd"]);
function GS(t) {
  return t.type !== "pseudo" ? !1 : c5n.has(t.name) ? !0 : t.name === "not" && Array.isArray(t.data) ? t.data.some(e => e.some(GS)) : !1;
}
function XNt(t, e, r) {
  let n = e != null ? parseInt(e, 10) : NaN;
  switch (t) {
    case "first":
      return 1;
    case "nth":
    case "eq":
      return isFinite(n) ? n >= 0 ? n + 1 : 1 / 0 : 0;
    case "lt":
      return isFinite(n) ? n >= 0 ? Math.min(n, r) : 1 / 0 : 0;
    case "gt":
      return isFinite(n) ? 1 / 0 : 0;
    case "odd":
      return 2 * r;
    case "even":
      return 2 * r - 1;
    case "last":
    case "not":
      return 1 / 0;
  }
}
function ZNt(t) {
  for (; t.parent;) t = t.parent;
  return t;
}
function VK(t) {
  let e = [],
    r = [];
  for (let n of t) n.some(GS) ? e.push(n) : r.push(n);
  return [r, e];
}
var u5n = {
  type: yx.SelectorType.Universal,
  namespace: null
};
var x5n = {
  type: yx.SelectorType.Pseudo,
  name: "scope",
  data: null
};
function RRe(t, e, r = {}) {
  return NRe([t], e, r);
}
function NRe(t, e, r = {}) {
  if (typeof e == "function") return t.some(e);
  let [n, i] = VK((0, yx.parse)(e));
  return n.length > 0 && t.some(jK(n, r)) || i.some(s => tDt(s, t, r).length > 0);
}
function l5n(t, e, r, n) {
  let i = typeof r == "string" ? parseInt(r, 10) : NaN;
  switch (t) {
    case "first":
    case "lt":
      return e;
    case "last":
      return e.length > 0 ? [e[e.length - 1]] : e;
    case "nth":
    case "eq":
      return isFinite(i) && Math.abs(i) < e.length ? [i < 0 ? e[e.length + i] : e[i]] : [];
    case "gt":
      return isFinite(i) ? e.slice(i + 1) : [];
    case "even":
      return e.filter((s, a) => a % 2 === 0);
    case "odd":
      return e.filter((s, a) => a % 2 === 1);
    case "not":
      {
        let s = new Set(eDt(r, e, n));
        return e.filter(a => !s.has(a));
      }
  }
}
function DRe(t, e, r = {}) {
  return eDt((0, yx.parse)(t), e, r);
}
function eDt(t, e, r) {
  if (e.length === 0) return [];
  let [n, i] = VK(t),
    s;
  if (n.length) {
    let a = TRe(e, n, r);
    if (i.length === 0) return a;
    a.length && (s = new Set(a));
  }
  for (let a = 0; a < i.length && s?.size !== e.length; a++) {
    let o = i[a];
    if ((s ? e.filter(x => jt(x) && !s.has(x)) : e).length === 0) break;
    let u = tDt(o, e, r);
    if (u.length) if (s) u.forEach(x => s.add(x));else {
      if (a === i.length - 1) return u;
      s = new Set(u);
    }
  }
  return typeof s < "u" ? s.size === e.length ? e : e.filter(a => s.has(a)) : [];
}
function tDt(t, e, r) {
  var n;
  if (t.some(yx.isTraversal)) {
    let i = (n = r.root) !== null && n !== void 0 ? n : ZNt(e[0]),
      s = {
        ...r,
        context: e,
        relativeSelector: !1
      };
    return t.push(x5n), QK(i, t, s, !0, e.length);
  }
  return QK(e, t, r, !1, e.length);
}
function rDt(t, e, r = {}, n = 1 / 0) {
  if (typeof t == "function") return nDt(e, t);
  let [i, s] = VK((0, yx.parse)(t)),
    a = s.map(o => QK(e, o, r, !0, n));
  return i.length && a.push(CRe(e, i, r, n)), a.length === 0 ? [] : a.length === 1 ? a[0] : i7(a.reduce((o, c) => [...o, ...c]));
}
function QK(t, e, r, n, i) {
  let s = e.findIndex(GS),
    a = e.slice(0, s),
    o = e[s],
    c = e.length - 1 === s ? i : 1 / 0,
    u = XNt(o.name, o.data, c);
  if (u === 0) return [];
  let l = (a.length === 0 && !Array.isArray(t) ? BS(t).filter(jt) : a.length === 0 ? (Array.isArray(t) ? t : [t]).filter(jt) : n || a.some(yx.isTraversal) ? CRe(t, [a], r, u) : TRe(t, [a], r)).slice(0, u),
    d = l5n(o.name, l, o.data, r);
  if (d.length === 0 || e.length === s + 1) return d;
  let f = e.slice(s + 1),
    p = f.some(yx.isTraversal);
  if (p) {
    if ((0, yx.isTraversal)(f[0])) {
      let {
        type: h
      } = f[0];
      (h === yx.SelectorType.Sibling || h === yx.SelectorType.Adjacent) && (d = HK(d, a7, !0)), f.unshift(u5n);
    }
    r = {
      ...r,
      relativeSelector: !1,
      rootFunc: h => d.includes(h)
    };
  } else r.rootFunc && r.rootFunc !== GK.trueFunc && (r = {
    ...r,
    rootFunc: GK.trueFunc
  });
  return f.some(GS) ? QK(d, f, r, !1, i) : p ? CRe(d, [f], r, i) : TRe(d, [f], r);
}
function CRe(t, e, r, n) {
  let i = jK(e, r, t);
  return nDt(t, i, n);
}
function nDt(t, e, r = 1 / 0) {
  let n = HK(t, a7, e.shouldTestNextSiblings);
  return TK(i => jt(i) && e(i), n, !0, r);
}
function TRe(t, e, r) {
  let n = (Array.isArray(t) ? t : [t]).filter(jt);
  if (n.length === 0) return n;
  let i = jK(e, r);
  return i === GK.trueFunc ? n : n.filter(i);
}
var f5n = /^\s*[~+]/;
function p5n(t) {
  var e;
  if (!t) return this._make([]);
  let r = this.toArray();
  if (typeof t != "string") {
    let s = ml(t) ? t.toArray() : [t];
    return this._make(s.filter(a => r.some(o => uRe(o, a))));
  }
  let n = f5n.test(t) ? r : this.children().toArray(),
    i = {
      context: r,
      root: (e = this._root) === null || e === void 0 ? void 0 : e[0],
      xmlMode: this.options.xmlMode,
      lowerCaseTags: this.options.lowerCaseTags,
      lowerCaseAttributeNames: this.options.lowerCaseAttributeNames,
      pseudos: this.options.pseudos,
      quirksMode: this.options.quirksMode
    };
  return this._make(rDt(t, n, i));
}
function PRe(t) {
  return function (e, ...r) {
    return function (n) {
      var i;
      let s = t(e, this);
      return n && (s = BRe(s, n, this.options.xmlMode, (i = this._root) === null || i === void 0 ? void 0 : i[0])), this._make(this.length > 1 && s.length > 1 ? r.reduce((a, o) => o(a), s) : s);
    };
  };
}
var AO = PRe((t, e) => {
  let r = [];
  for (let n = 0; n < e.length; n++) {
    let i = t(e[n]);
    r.push(i);
  }
  return new Array().concat(...r);
});
var ORe = PRe((t, e) => {
  let r = [];
  for (let n = 0; n < e.length; n++) {
    let i = t(e[n]);
    i !== null && r.push(i);
  }
  return r;
});
function kRe(t, ...e) {
  let r = null,
    n = PRe((i, s) => {
      let a = [];
      return cs(s, o => {
        for (let c; (c = i(o)) && !r?.(c, a.length); o = c) a.push(c);
      }), a;
    })(t, ...e);
  return function (i, s) {
    r = typeof i == "string" ? o => RRe(o, i, this.options) : i ? _O(i) : null;
    let a = n.call(this, s);
    return r = null, a;
  };
}
function QS(t) {
  return Array.from(new Set(t));
}
var h5n = ORe(({
  parent: t
}) => t && !_p(t) ? t : null, QS);
var m5n = AO(t => {
  let e = [];
  for (; t.parent && !_p(t.parent);) e.push(t.parent), t = t.parent;
  return e;
}, i7, t => t.reverse());
var g5n = kRe(({
  parent: t
}) => t && !_p(t) ? t : null, i7, t => t.reverse());
function y5n(t) {
  var e;
  let r = [];
  if (!t) return this._make(r);
  let n = {
      xmlMode: this.options.xmlMode,
      root: (e = this._root) === null || e === void 0 ? void 0 : e[0]
    },
    i = typeof t == "string" ? s => RRe(s, t, n) : _O(t);
  return cs(this, s => {
    for (; s && jt(s);) {
      if (i(s, 0)) {
        r.includes(s) || r.push(s);
        break;
      }
      s = s.parent;
    }
  }), this._make(r);
}
var b5n = ORe(t => wK(t));
var A5n = AO(t => {
  let e = [];
  for (; t.next;) t = t.next, jt(t) && e.push(t);
  return e;
}, QS);
var _5n = kRe(t => wK(t), QS);
var E5n = ORe(t => CK(t));
var v5n = AO(t => {
  let e = [];
  for (; t.prev;) t = t.prev, jt(t) && e.push(t);
  return e;
}, QS);
var I5n = kRe(t => CK(t), QS);
var S5n = AO(t => iRe(t).filter(e => jt(e) && e !== t), i7);
var w5n = AO(t => BS(t).filter(jt), QS);
function C5n() {
  let t = this.toArray().reduce((e, r) => Ki(r) ? e.concat(r.children) : e, []);
  return this._make(t);
}
function T5n(t) {
  let e = 0,
    r = this.length;
  for (; e < r && t.call(this[e], e, this[e]) !== !1;) ++e;
  return this;
}
function R5n(t) {
  let e = [];
  for (let r = 0; r < this.length; r++) {
    let n = this[r],
      i = t.call(n, r, n);
    i != null && (e = e.concat(i));
  }
  return this._make(e);
}
function _O(t) {
  return typeof t == "function" ? (e, r) => t.call(e, r, e) : ml(t) ? e => Array.prototype.includes.call(t, e) : function (e) {
    return t === e;
  };
}
function N5n(t) {
  var e;
  return this._make(BRe(this.toArray(), t, this.options.xmlMode, (e = this._root) === null || e === void 0 ? void 0 : e[0]));
}
function BRe(t, e, r, n) {
  return typeof e == "string" ? DRe(e, t, {
    xmlMode: r,
    root: n
  }) : t.filter(_O(e));
}
function D5n(t) {
  let e = this.toArray();
  return typeof t == "string" ? NRe(e.filter(jt), t, this.options) : t ? e.some(_O(t)) : !1;
}
function P5n(t) {
  let e = this.toArray();
  if (typeof t == "string") {
    let r = new Set(DRe(t, e, this.options));
    e = e.filter(n => !r.has(n));
  } else {
    let r = _O(t);
    e = e.filter((n, i) => !r(n, i));
  }
  return this._make(e);
}
function O5n(t) {
  return this.filter(typeof t == "string" ? `:has(${t})` : (e, r) => this._make(r).find(t).length > 0);
}
function k5n() {
  return this.length > 1 ? this._make(this[0]) : this;
}
function B5n() {
  return this.length > 0 ? this._make(this[this.length - 1]) : this;
}
function M5n(t) {
  var e;
  return t = +t, t === 0 && this.length <= 1 ? this : (t < 0 && (t = this.length + t), this._make((e = this[t]) !== null && e !== void 0 ? e : []));
}
function L5n(t) {
  return t == null ? this.toArray() : this[t < 0 ? this.length + t : t];
}
function U5n() {
  return Array.prototype.slice.call(this);
}
function $5n(t) {
  let e, r;
  return t == null ? (e = this.parent().children(), r = this[0]) : typeof t == "string" ? (e = this._make(t), r = this[0]) : (e = this, r = ml(t) ? t[0] : t), Array.prototype.indexOf.call(e, r);
}
function F5n(t, e) {
  return this._make(Array.prototype.slice.call(this, t, e));
}
function q5n() {
  var t;
  return (t = this.prevObject) !== null && t !== void 0 ? t : this._make([]);
}
function j5n(t, e) {
  let r = this._make(t, e),
    n = i7([...this.get(), ...r.get()]);
  return this._make(n);
}
function H5n(t) {
  return this.prevObject ? this.add(t ? this.prevObject.filter(t) : this.prevObject) : this;
}
var LRe = {};
ui(LRe, {
  _makeDomArray: () => V5n,
  after: () => Z5n,
  append: () => z5n,
  appendTo: () => G5n,
  before: () => tSn,
  clone: () => uSn,
  empty: () => sSn,
  html: () => aSn,
  insertAfter: () => eSn,
  insertBefore: () => rSn,
  prepend: () => Y5n,
  prependTo: () => Q5n,
  remove: () => nSn,
  replaceWith: () => iSn,
  text: () => cSn,
  toString: () => oSn,
  unwrap: () => J5n,
  wrap: () => K5n,
  wrapAll: () => X5n,
  wrapInner: () => W5n
});
function iDt(t) {
  return function (r, n, i, s) {
    if (typeof Buffer < "u" && Buffer.isBuffer(r) && (r = r.toString()), typeof r == "string") return t(r, n, i, s);
    let a = r;
    if (!Array.isArray(a) && _p(a)) return a;
    let o = new hl([]);
    return u7(a, o), o;
  };
}
function u7(t, e) {
  let r = Array.isArray(t) ? t : [t];
  e ? e.children = r : e = null;
  for (let n = 0; n < r.length; n++) {
    let i = r[n];
    i.parent && i.parent.children !== r && Og(i), e ? (i.prev = r[n - 1] || null, i.next = r[n + 1] || null) : i.prev = i.next = null, i.parent = e;
  }
  return e;
}
function V5n(t, e) {
  return t == null ? [] : ml(t) ? e ? PK(t.get()) : t.get() : Array.isArray(t) ? t.reduce((r, n) => r.concat(this._makeDomArray(n, e)), []) : typeof t == "string" ? this._parse(t, this.options, !1, null).children : e ? PK([t]) : [t];
}
function sDt(t) {
  return function (...e) {
    let r = this.length - 1;
    return cs(this, (n, i) => {
      if (!Ki(n)) return;
      let s = typeof e[0] == "function" ? e[0].call(n, i, this._render(n.children)) : e,
        a = this._makeDomArray(s, i < r);
      t(a, n.children, n);
    });
  };
}
function x7(t, e, r, n, i) {
  var s, a;
  let o = [e, r, ...n],
    c = e === 0 ? null : t[e - 1],
    u = e + r >= t.length ? null : t[e + r];
  for (let x = 0; x < n.length; ++x) {
    let l = n[x],
      d = l.parent;
    if (d) {
      let p = d.children.indexOf(l);
      p > -1 && (d.children.splice(p, 1), i === d && e > p && o[0]--);
    }
    l.parent = i, l.prev && (l.prev.next = (s = l.next) !== null && s !== void 0 ? s : null), l.next && (l.next.prev = (a = l.prev) !== null && a !== void 0 ? a : null), l.prev = x === 0 ? c : n[x - 1], l.next = x === n.length - 1 ? u : n[x + 1];
  }
  return c && (c.next = n[0]), u && (u.prev = n[n.length - 1]), t.splice(...o);
}
function G5n(t) {
  return (ml(t) ? t : this._make(t)).append(this), this;
}
function Q5n(t) {
  return (ml(t) ? t : this._make(t)).prepend(this), this;
}
var z5n = sDt((t, e, r) => {
  x7(e, e.length, 0, t, r);
});
var Y5n = sDt((t, e, r) => {
  x7(e, 0, 0, t, r);
});
function aDt(t) {
  return function (e) {
    let r = this.length - 1,
      n = this.parents().last();
    for (let i = 0; i < this.length; i++) {
      let s = this[i],
        a = typeof e == "function" ? e.call(s, i, s) : typeof e == "string" && !pO(e) ? n.find(e).clone() : e,
        [o] = this._makeDomArray(a, i < r);
      if (!o || !Ki(o)) continue;
      let c = o,
        u = 0;
      for (; u < c.children.length;) {
        let x = c.children[u];
        jt(x) ? (c = x, u = 0) : u++;
      }
      t(s, c, [o]);
    }
    return this;
  };
}
var K5n = aDt((t, e, r) => {
  let {
    parent: n
  } = t;
  if (!n) return;
  let i = n.children,
    s = i.indexOf(t);
  u7([t], e), x7(i, s, 0, r, n);
});
var W5n = aDt((t, e, r) => {
  Ki(t) && (u7(t.children, e), u7(r, t));
});
function J5n(t) {
  return this.parent(t).not("body").each((e, r) => {
    this._make(r).replaceWith(r.children);
  }), this;
}
function X5n(t) {
  let e = this[0];
  if (e) {
    let r = this._make(typeof t == "function" ? t.call(e, 0, e) : t).insertBefore(e),
      n;
    for (let s = 0; s < r.length; s++) r[s].type === "tag" && (n = r[s]);
    let i = 0;
    for (; n && i < n.children.length;) {
      let s = n.children[i];
      s.type === "tag" ? (n = s, i = 0) : i++;
    }
    n && this._make(n).append(this);
  }
  return this;
}
function Z5n(...t) {
  let e = this.length - 1;
  return cs(this, (r, n) => {
    let {
      parent: i
    } = r;
    if (!Ki(r) || !i) return;
    let s = i.children,
      a = s.indexOf(r);
    if (a < 0) return;
    let o = typeof t[0] == "function" ? t[0].call(r, n, this._render(r.children)) : t,
      c = this._makeDomArray(o, n < e);
    x7(s, a + 1, 0, c, i);
  });
}
function eSn(t) {
  typeof t == "string" && (t = this._make(t)), this.remove();
  let e = [];
  return this._makeDomArray(t).forEach(r => {
    let n = this.clone().toArray(),
      {
        parent: i
      } = r;
    if (!i) return;
    let s = i.children,
      a = s.indexOf(r);
    a < 0 || (x7(s, a + 1, 0, n, i), e.push(...n));
  }), this._make(e);
}
function tSn(...t) {
  let e = this.length - 1;
  return cs(this, (r, n) => {
    let {
      parent: i
    } = r;
    if (!Ki(r) || !i) return;
    let s = i.children,
      a = s.indexOf(r);
    if (a < 0) return;
    let o = typeof t[0] == "function" ? t[0].call(r, n, this._render(r.children)) : t,
      c = this._makeDomArray(o, n < e);
    x7(s, a, 0, c, i);
  });
}
function rSn(t) {
  let e = this._make(t);
  this.remove();
  let r = [];
  return cs(e, n => {
    let i = this.clone().toArray(),
      {
        parent: s
      } = n;
    if (!s) return;
    let a = s.children,
      o = a.indexOf(n);
    o < 0 || (x7(a, o, 0, i, s), r.push(...i));
  }), this._make(r);
}
function nSn(t) {
  let e = t ? this.filter(t) : this;
  return cs(e, r => {
    Og(r), r.prev = r.next = r.parent = null;
  }), this;
}
function iSn(t) {
  return cs(this, (e, r) => {
    let {
      parent: n
    } = e;
    if (!n) return;
    let i = n.children,
      s = typeof t == "function" ? t.call(e, r, e) : t,
      a = this._makeDomArray(s);
    u7(a, null);
    let o = i.indexOf(e);
    x7(i, o, 1, a, n), a.includes(e) || (e.parent = e.prev = e.next = null);
  });
}
function sSn() {
  return cs(this, t => {
    Ki(t) && (t.children.forEach(e => {
      e.next = e.prev = e.parent = null;
    }), t.children.length = 0);
  });
}
function aSn(t) {
  if (t === void 0) {
    let e = this[0];
    return !e || !Ki(e) ? null : this._render(e.children);
  }
  return cs(this, e => {
    if (!Ki(e)) return;
    e.children.forEach(n => {
      n.next = n.prev = n.parent = null;
    });
    let r = ml(t) ? t.toArray() : this._parse(`${t}`, this.options, !1, e).children;
    u7(r, e);
  });
}
function oSn() {
  return this._render(this);
}
function cSn(t) {
  return t === void 0 ? kg(this) : typeof t == "function" ? cs(this, (e, r) => this._make(e).text(t.call(e, r, kg([e])))) : cs(this, e => {
    if (!Ki(e)) return;
    e.children.forEach(n => {
      n.next = n.prev = n.parent = null;
    });
    let r = new Zh(`${t}`);
    u7(r, e);
  });
}
function uSn() {
  return this._make(PK(this.get()));
}
var URe = {};
ui(URe, {
  css: () => xSn
});
function xSn(t, e) {
  if (t != null && e != null || typeof t == "object" && !Array.isArray(t)) return cs(this, (r, n) => {
    jt(r) && oDt(r, t, e, n);
  });
  if (this.length !== 0) return cDt(this[0], t);
}
function oDt(t, e, r, n) {
  if (typeof e == "string") {
    let i = cDt(t),
      s = typeof r == "function" ? r.call(t, n, i[e]) : r;
    s === "" ? delete i[e] : s != null && (i[e] = s), t.attribs.style = lSn(i);
  } else typeof e == "object" && Object.keys(e).forEach((i, s) => {
    oDt(t, i, e[i], s);
  });
}
function cDt(t, e) {
  if (!t || !jt(t)) return;
  let r = dSn(t.attribs.style);
  if (typeof e == "string") return r[e];
  if (Array.isArray(e)) {
    let n = {};
    return e.forEach(i => {
      r[i] != null && (n[i] = r[i]);
    }), n;
  }
  return r;
}
function lSn(t) {
  return Object.keys(t).reduce((e, r) => `${e}${e ? " " : ""}${r}: ${t[r]};`, "");
}
function dSn(t) {
  if (t = (t || "").trim(), !t) return {};
  let e = {},
    r;
  for (let n of t.split(";")) {
    let i = n.indexOf(":");
    if (i < 1 || i === n.length - 1) {
      let s = n.trimEnd();
      s.length > 0 && r !== void 0 && (e[r] += `;${s}`);
    } else r = n.slice(0, i).trim(), e[r] = n.slice(i + 1).trim();
  }
  return e;
}
var $Re = {};
ui($Re, {
  serialize: () => pSn,
  serializeArray: () => hSn
});
var uDt = "input,select,textarea,keygen";
var fSn = /%20/g;
var xDt = /\r?\n/g;
function pSn() {
  return this.serializeArray().map(r => `${encodeURIComponent(r.name)}=${encodeURIComponent(r.value)}`).join("&").replace(fSn, "+");
}
function hSn() {
  return this.map((t, e) => {
    let r = this._make(e);
    return jt(e) && e.name === "form" ? r.find(uDt).toArray() : r.filter(uDt).toArray();
  }).filter("[name!=\"\"]:enabled:not(:submit, :button, :image, :reset, :file):matches([checked], :not(:checkbox, :radio))").map((t, e) => {
    var r;
    let n = this._make(e),
      i = n.attr("name"),
      s = (r = n.val()) !== null && r !== void 0 ? r : "";
    return Array.isArray(s) ? s.map(a => ({
      name: i,
      value: a.replace(xDt, `\r
`)
    })) : {
      name: i,
      value: s.replace(xDt, `\r
`)
    };
  }).toArray();
}
var l7 = class {
  constructor(e, r, n) {
    if (this.length = 0, this.options = n, this._root = r, e) {
      for (let i = 0; i < e.length; i++) this[i] = e[i];
      this.length = e.length;
    }
  }
};
l7.prototype.cheerio = "[cheerio object]";
l7.prototype.splice = Array.prototype.splice;
l7.prototype[Symbol.iterator] = Array.prototype[Symbol.iterator];
Object.assign(l7.prototype, fRe, MRe, LRe, URe, $Re);
function lDt(t, e) {
  return function r(n, i, s = !0) {
    if (n == null) throw new Error("cheerio.load() expects a string");
    let a = {
        ...sO,
        ...aO(i)
      },
      o = t(n, a, s, null);
    class c extends l7 {
      _make(l, d) {
        let f = u(l, d);
        return f.prevObject = this, f;
      }
      _parse(l, d, f, p) {
        return t(l, d, f, p);
      }
      _render(l) {
        return e(l, this.options);
      }
    }
    function u(x, l, d = o, f) {
      if (x && ml(x)) return x;
      let p = {
          ...a,
          ...aO(f)
        },
        h = typeof d == "string" ? [t(d, p, !1, null)] : "length" in d ? d : [d],
        m = ml(h) ? h : new c(h, null, p);
      if (m._root = m, !x) return new c(void 0, m, p);
      let g = typeof x == "string" && pO(x) ? t(x, p, !1, null).children : mSn(x) ? [x] : Array.isArray(x) ? x : void 0,
        y = new c(g, m, p);
      if (g) return y;
      if (typeof x != "string") throw new Error("Unexpected type of selector");
      let b = x,
        A = l ? typeof l == "string" ? pO(l) ? new c([t(l, p, !1, null)], m, p) : (b = `${l} ${b}`, m) : ml(l) ? l : new c(Array.isArray(l) ? l : [l], m, p) : m;
      return A ? A.find(b) : y;
    }
    return Object.assign(u, o7, {
      load: r,
      _root: o,
      _options: a,
      fn: c.prototype,
      prototype: c.prototype
    }), u;
  };
}
function mSn(t) {
  return !!t.name || t.type === "root" || t.type === "text" || t.type === "comment";
}
var gSn = new Set([65534, 65535, 131070, 131071, 196606, 196607, 262142, 262143, 327678, 327679, 393214, 393215, 458750, 458751, 524286, 524287, 589822, 589823, 655358, 655359, 720894, 720895, 786430, 786431, 851966, 851967, 917502, 917503, 983038, 983039, 1048574, 1048575, 1114110, 1114111]);
var gs = "�";
var le;
(function (t) {
  t[t.EOF = -1] = "EOF", t[t.NULL = 0] = "NULL", t[t.TABULATION = 9] = "TABULATION", t[t.CARRIAGE_RETURN = 13] = "CARRIAGE_RETURN", t[t.LINE_FEED = 10] = "LINE_FEED", t[t.FORM_FEED = 12] = "FORM_FEED", t[t.SPACE = 32] = "SPACE", t[t.EXCLAMATION_MARK = 33] = "EXCLAMATION_MARK", t[t.QUOTATION_MARK = 34] = "QUOTATION_MARK", t[t.AMPERSAND = 38] = "AMPERSAND", t[t.APOSTROPHE = 39] = "APOSTROPHE", t[t.HYPHEN_MINUS = 45] = "HYPHEN_MINUS", t[t.SOLIDUS = 47] = "SOLIDUS", t[t.DIGIT_0 = 48] = "DIGIT_0", t[t.DIGIT_9 = 57] = "DIGIT_9", t[t.SEMICOLON = 59] = "SEMICOLON", t[t.LESS_THAN_SIGN = 60] = "LESS_THAN_SIGN", t[t.EQUALS_SIGN = 61] = "EQUALS_SIGN", t[t.GREATER_THAN_SIGN = 62] = "GREATER_THAN_SIGN", t[t.QUESTION_MARK = 63] = "QUESTION_MARK", t[t.LATIN_CAPITAL_A = 65] = "LATIN_CAPITAL_A", t[t.LATIN_CAPITAL_Z = 90] = "LATIN_CAPITAL_Z", t[t.RIGHT_SQUARE_BRACKET = 93] = "RIGHT_SQUARE_BRACKET", t[t.GRAVE_ACCENT = 96] = "GRAVE_ACCENT", t[t.LATIN_SMALL_A = 97] = "LATIN_SMALL_A", t[t.LATIN_SMALL_Z = 122] = "LATIN_SMALL_Z";
})(le || (le = {}));
var au = {
  DASH_DASH: "--",
  CDATA_START: "[CDATA[",
  DOCTYPE: "doctype",
  SCRIPT: "script",
  PUBLIC: "public",
  SYSTEM: "system"
};
function zK(t) {
  return t >= 55296 && t <= 57343;
}
function dDt(t) {
  return t >= 56320 && t <= 57343;
}
function fDt(t, e) {
  return (t - 55296) * 1024 + 9216 + e;
}
function YK(t) {
  return t !== 32 && t !== 10 && t !== 13 && t !== 9 && t !== 12 && t >= 1 && t <= 31 || t >= 127 && t <= 159;
}
function KK(t) {
  return t >= 64976 && t <= 65007 || gSn.has(t);
}
var je;
(function (t) {
  t.controlCharacterInInputStream = "control-character-in-input-stream", t.noncharacterInInputStream = "noncharacter-in-input-stream", t.surrogateInInputStream = "surrogate-in-input-stream", t.nonVoidHtmlElementStartTagWithTrailingSolidus = "non-void-html-element-start-tag-with-trailing-solidus", t.endTagWithAttributes = "end-tag-with-attributes", t.endTagWithTrailingSolidus = "end-tag-with-trailing-solidus", t.unexpectedSolidusInTag = "unexpected-solidus-in-tag", t.unexpectedNullCharacter = "unexpected-null-character", t.unexpectedQuestionMarkInsteadOfTagName = "unexpected-question-mark-instead-of-tag-name", t.invalidFirstCharacterOfTagName = "invalid-first-character-of-tag-name", t.unexpectedEqualsSignBeforeAttributeName = "unexpected-equals-sign-before-attribute-name", t.missingEndTagName = "missing-end-tag-name", t.unexpectedCharacterInAttributeName = "unexpected-character-in-attribute-name", t.unknownNamedCharacterReference = "unknown-named-character-reference", t.missingSemicolonAfterCharacterReference = "missing-semicolon-after-character-reference", t.unexpectedCharacterAfterDoctypeSystemIdentifier = "unexpected-character-after-doctype-system-identifier", t.unexpectedCharacterInUnquotedAttributeValue = "unexpected-character-in-unquoted-attribute-value", t.eofBeforeTagName = "eof-before-tag-name", t.eofInTag = "eof-in-tag", t.missingAttributeValue = "missing-attribute-value", t.missingWhitespaceBetweenAttributes = "missing-whitespace-between-attributes", t.missingWhitespaceAfterDoctypePublicKeyword = "missing-whitespace-after-doctype-public-keyword", t.missingWhitespaceBetweenDoctypePublicAndSystemIdentifiers = "missing-whitespace-between-doctype-public-and-system-identifiers", t.missingWhitespaceAfterDoctypeSystemKeyword = "missing-whitespace-after-doctype-system-keyword", t.missingQuoteBeforeDoctypePublicIdentifier = "missing-quote-before-doctype-public-identifier", t.missingQuoteBeforeDoctypeSystemIdentifier = "missing-quote-before-doctype-system-identifier", t.missingDoctypePublicIdentifier = "missing-doctype-public-identifier", t.missingDoctypeSystemIdentifier = "missing-doctype-system-identifier", t.abruptDoctypePublicIdentifier = "abrupt-doctype-public-identifier", t.abruptDoctypeSystemIdentifier = "abrupt-doctype-system-identifier", t.cdataInHtmlContent = "cdata-in-html-content", t.incorrectlyOpenedComment = "incorrectly-opened-comment", t.eofInScriptHtmlCommentLikeText = "eof-in-script-html-comment-like-text", t.eofInDoctype = "eof-in-doctype", t.nestedComment = "nested-comment", t.abruptClosingOfEmptyComment = "abrupt-closing-of-empty-comment", t.eofInComment = "eof-in-comment", t.incorrectlyClosedComment = "incorrectly-closed-comment", t.eofInCdata = "eof-in-cdata", t.absenceOfDigitsInNumericCharacterReference = "absence-of-digits-in-numeric-character-reference", t.nullCharacterReference = "null-character-reference", t.surrogateCharacterReference = "surrogate-character-reference", t.characterReferenceOutsideUnicodeRange = "character-reference-outside-unicode-range", t.controlCharacterReference = "control-character-reference", t.noncharacterCharacterReference = "noncharacter-character-reference", t.missingWhitespaceBeforeDoctypeName = "missing-whitespace-before-doctype-name", t.missingDoctypeName = "missing-doctype-name", t.invalidCharacterSequenceAfterDoctypeName = "invalid-character-sequence-after-doctype-name", t.duplicateAttribute = "duplicate-attribute", t.nonConformingDoctype = "non-conforming-doctype", t.missingDoctype = "missing-doctype", t.misplacedDoctype = "misplaced-doctype", t.endTagWithoutMatchingOpenElement = "end-tag-without-matching-open-element", t.closingOfElementWithOpenChildElements = "closing-of-element-with-open-child-elements", t.disallowedContentInNoscriptInHead = "disallowed-content-in-noscript-in-head", t.openElementsLeftAfterEof = "open-elements-left-after-eof", t.abandonedHeadElementChild = "abandoned-head-element-child", t.misplacedStartTagForHeadElement = "misplaced-start-tag-for-head-element", t.nestedNoscriptInHead = "nested-noscript-in-head", t.eofInElementThatCanContainOnlyText = "eof-in-element-that-can-contain-only-text";
})(je || (je = {}));
var bSn = 65536;
var WK = class {
  constructor(e) {
    this.handler = e, this.html = "", this.pos = -1, this.lastGapPos = -2, this.gapStack = [], this.skipNextNewLine = !1, this.lastChunkWritten = !1, this.endOfChunkHit = !1, this.bufferWaterline = bSn, this.isEol = !1, this.lineStartPos = 0, this.droppedBufferSize = 0, this.line = 1, this.lastErrOffset = -1;
  }
  get col() {
    return this.pos - this.lineStartPos + +(this.lastGapPos !== this.pos);
  }
  get offset() {
    return this.droppedBufferSize + this.pos;
  }
  getError(e, r) {
    let {
        line: n,
        col: i,
        offset: s
      } = this,
      a = i + r,
      o = s + r;
    return {
      code: e,
      startLine: n,
      endLine: n,
      startCol: a,
      endCol: a,
      startOffset: o,
      endOffset: o
    };
  }
  _err(e) {
    this.handler.onParseError && this.lastErrOffset !== this.offset && (this.lastErrOffset = this.offset, this.handler.onParseError(this.getError(e, 0)));
  }
  _addGap() {
    this.gapStack.push(this.lastGapPos), this.lastGapPos = this.pos;
  }
  _processSurrogate(e) {
    if (this.pos !== this.html.length - 1) {
      let r = this.html.charCodeAt(this.pos + 1);
      if (dDt(r)) return this.pos++, this._addGap(), fDt(e, r);
    } else if (!this.lastChunkWritten) return this.endOfChunkHit = !0, le.EOF;
    return this._err(je.surrogateInInputStream), e;
  }
  willDropParsedChunk() {
    return this.pos > this.bufferWaterline;
  }
  dropParsedChunk() {
    this.willDropParsedChunk() && (this.html = this.html.substring(this.pos), this.lineStartPos -= this.pos, this.droppedBufferSize += this.pos, this.pos = 0, this.lastGapPos = -2, this.gapStack.length = 0);
  }
  write(e, r) {
    this.html.length > 0 ? this.html += e : this.html = e, this.endOfChunkHit = !1, this.lastChunkWritten = r;
  }
  insertHtmlAtCurrentPos(e) {
    this.html = this.html.substring(0, this.pos + 1) + e + this.html.substring(this.pos + 1), this.endOfChunkHit = !1;
  }
  startsWith(e, r) {
    if (this.pos + e.length > this.html.length) return this.endOfChunkHit = !this.lastChunkWritten, !1;
    if (r) return this.html.startsWith(e, this.pos);
    for (let n = 0; n < e.length; n++) if ((this.html.charCodeAt(this.pos + n) | 32) !== e.charCodeAt(n)) return !1;
    return !0;
  }
  peek(e) {
    let r = this.pos + e;
    if (r >= this.html.length) return this.endOfChunkHit = !this.lastChunkWritten, le.EOF;
    let n = this.html.charCodeAt(r);
    return n === le.CARRIAGE_RETURN ? le.LINE_FEED : n;
  }
  advance() {
    if (this.pos++, this.isEol && (this.isEol = !1, this.line++, this.lineStartPos = this.pos), this.pos >= this.html.length) return this.endOfChunkHit = !this.lastChunkWritten, le.EOF;
    let e = this.html.charCodeAt(this.pos);
    return e === le.CARRIAGE_RETURN ? (this.isEol = !0, this.skipNextNewLine = !0, le.LINE_FEED) : e === le.LINE_FEED && (this.isEol = !0, this.skipNextNewLine) ? (this.line--, this.skipNextNewLine = !1, this._addGap(), this.advance()) : (this.skipNextNewLine = !1, zK(e) && (e = this._processSurrogate(e)), this.handler.onParseError === null || e > 31 && e < 127 || e === le.LINE_FEED || e === le.CARRIAGE_RETURN || e > 159 && e < 64976 || this._checkForProblematicCharacters(e), e);
  }
  _checkForProblematicCharacters(e) {
    YK(e) ? this._err(je.controlCharacterInInputStream) : KK(e) && this._err(je.noncharacterInInputStream);
  }
  retreat(e) {
    for (this.pos -= e; this.pos < this.lastGapPos;) this.lastGapPos = this.gapStack.pop(), this.pos--;
    this.isEol = !1;
  }
};
var $n;
(function (t) {
  t[t.CHARACTER = 0] = "CHARACTER", t[t.NULL_CHARACTER = 1] = "NULL_CHARACTER", t[t.WHITESPACE_CHARACTER = 2] = "WHITESPACE_CHARACTER", t[t.START_TAG = 3] = "START_TAG", t[t.END_TAG = 4] = "END_TAG", t[t.COMMENT = 5] = "COMMENT", t[t.DOCTYPE = 6] = "DOCTYPE", t[t.EOF = 7] = "EOF", t[t.HIBERNATION = 8] = "HIBERNATION";
})($n || ($n = {}));
function JK(t, e) {
  for (let r = t.attrs.length - 1; r >= 0; r--) if (t.attrs[r].name === e) return t.attrs[r].value;
  return null;
}
var XK = new Uint16Array("ᵁ<Õıʊҝջאٵ۞ޢߖࠏ੊ઑඡ๭༉༦჊ረዡᐕᒝᓃᓟᔥ\0\0\0\0\0\0ᕫᛍᦍᰒᷝ὾⁠↰⊍⏀⏻⑂⠤⤒ⴈ⹈⿎〖㊺㘹㞬㣾㨨㩱㫠㬮ࠀEMabcfglmnoprstu\\bfms¦³¹ÈÏlig耻Æ䃆P耻&䀦cute耻Á䃁reve;䄂Āiyx}rc耻Â䃂;䐐r;쀀𝔄rave耻À䃀pha;䎑acr;䄀d;橓Āgp¡on;䄄f;쀀𝔸plyFunction;恡ing耻Å䃅Ācs¾Ãr;쀀𝒜ign;扔ilde耻Ã䃃ml耻Ä䃄ЀaceforsuåûþėĜĢħĪĀcrêòkslash;或Ŷöø;櫧ed;挆y;䐑ƀcrtąċĔause;戵noullis;愬a;䎒r;쀀𝔅pf;쀀𝔹eve;䋘còēmpeq;扎܀HOacdefhilorsuōőŖƀƞƢƵƷƺǜȕɳɸɾcy;䐧PY耻©䂩ƀcpyŝŢźute;䄆Ā;iŧŨ拒talDifferentialD;慅leys;愭ȀaeioƉƎƔƘron;䄌dil耻Ç䃇rc;䄈nint;戰ot;䄊ĀdnƧƭilla;䂸terDot;䂷òſi;䎧rcleȀDMPTǇǋǑǖot;抙inus;抖lus;投imes;抗oĀcsǢǸkwiseContourIntegral;戲eCurlyĀDQȃȏoubleQuote;思uote;怙ȀlnpuȞȨɇɕonĀ;eȥȦ户;橴ƀgitȯȶȺruent;扡nt;戯ourIntegral;戮ĀfrɌɎ;愂oduct;成nterClockwiseContourIntegral;戳oss;樯cr;쀀𝒞pĀ;Cʄʅ拓ap;才րDJSZacefiosʠʬʰʴʸˋ˗ˡ˦̳ҍĀ;oŹʥtrahd;椑cy;䐂cy;䐅cy;䐏ƀgrsʿ˄ˇger;怡r;憡hv;櫤Āayː˕ron;䄎;䐔lĀ;t˝˞戇a;䎔r;쀀𝔇Āaf˫̧Ācm˰̢riticalȀADGT̖̜̀̆cute;䂴oŴ̋̍;䋙bleAcute;䋝rave;䁠ilde;䋜ond;拄ferentialD;慆Ѱ̽\0\0\0͔͂\0Ѕf;쀀𝔻ƀ;DE͈͉͍䂨ot;惜qual;扐blèCDLRUVͣͲ΂ϏϢϸontourIntegraìȹoɴ͹\0\0ͻ»͉nArrow;懓Āeo·ΤftƀARTΐΖΡrrow;懐ightArrow;懔eåˊngĀLRΫτeftĀARγιrrow;柸ightArrow;柺ightArrow;柹ightĀATϘϞrrow;懒ee;抨pɁϩ\0\0ϯrrow;懑ownArrow;懕erticalBar;戥ǹABLRTaВЪаўѿͼrrowƀ;BUНОТ憓ar;椓pArrow;懵reve;䌑eft˒к\0ц\0ѐightVector;楐eeVector;楞ectorĀ;Bљњ憽ar;楖ightǔѧ\0ѱeeVector;楟ectorĀ;BѺѻ懁ar;楗eeĀ;A҆҇护rrow;憧ĀctҒҗr;쀀𝒟rok;䄐ࠀNTacdfglmopqstuxҽӀӄӋӞӢӧӮӵԡԯԶՒ՝ՠեG;䅊H耻Ð䃐cute耻É䃉ƀaiyӒӗӜron;䄚rc耻Ê䃊;䐭ot;䄖r;쀀𝔈rave耻È䃈ement;戈ĀapӺӾcr;䄒tyɓԆ\0\0ԒmallSquare;旻erySmallSquare;斫ĀgpԦԪon;䄘f;쀀𝔼silon;䎕uĀaiԼՉlĀ;TՂՃ橵ilde;扂librium;懌Āci՗՚r;愰m;橳a;䎗ml耻Ë䃋Āipժկsts;戃onentialE;慇ʀcfiosօֈ֍ֲ׌y;䐤r;쀀𝔉lledɓ֗\0\0֣mallSquare;旼erySmallSquare;斪Ͱֺ\0ֿ\0\0ׄf;쀀𝔽All;戀riertrf;愱cò׋؀JTabcdfgorstר׬ׯ׺؀ؒؖ؛؝أ٬ٲcy;䐃耻>䀾mmaĀ;d׷׸䎓;䏜reve;䄞ƀeiy؇،ؐdil;䄢rc;䄜;䐓ot;䄠r;쀀𝔊;拙pf;쀀𝔾eater̀EFGLSTصلَٖٛ٦qualĀ;Lؾؿ扥ess;招ullEqual;执reater;檢ess;扷lantEqual;橾ilde;扳cr;쀀𝒢;扫ЀAacfiosuڅڋږڛڞڪھۊRDcy;䐪Āctڐڔek;䋇;䁞irc;䄤r;愌lbertSpace;愋ǰگ\0ڲf;愍izontalLine;攀Āctۃۅòکrok;䄦mpńېۘownHumðįqual;扏܀EJOacdfgmnostuۺ۾܃܇܎ܚܞܡܨ݄ݸދޏޕcy;䐕lig;䄲cy;䐁cute耻Í䃍Āiyܓܘrc耻Î䃎;䐘ot;䄰r;愑rave耻Ì䃌ƀ;apܠܯܿĀcgܴܷr;䄪inaryI;慈lieóϝǴ݉\0ݢĀ;eݍݎ戬Āgrݓݘral;戫section;拂isibleĀCTݬݲomma;恣imes;恢ƀgptݿރވon;䄮f;쀀𝕀a;䎙cr;愐ilde;䄨ǫޚ\0ޞcy;䐆l耻Ï䃏ʀcfosuެ޷޼߂ߐĀiyޱ޵rc;䄴;䐙r;쀀𝔍pf;쀀𝕁ǣ߇\0ߌr;쀀𝒥rcy;䐈kcy;䐄΀HJacfosߤߨ߽߬߱ࠂࠈcy;䐥cy;䐌ppa;䎚Āey߶߻dil;䄶;䐚r;쀀𝔎pf;쀀𝕂cr;쀀𝒦րJTaceflmostࠥࠩࠬࡐࡣ঳সে্਷ੇcy;䐉耻<䀼ʀcmnpr࠷࠼ࡁࡄࡍute;䄹bda;䎛g;柪lacetrf;愒r;憞ƀaeyࡗ࡜ࡡron;䄽dil;䄻;䐛Āfsࡨ॰tԀACDFRTUVarࡾࢩࢱࣦ࣠ࣼयज़ΐ४Ānrࢃ࢏gleBracket;柨rowƀ;BR࢙࢚࢞憐ar;懤ightArrow;懆eiling;挈oǵࢷ\0ࣃbleBracket;柦nǔࣈ\0࣒eeVector;楡ectorĀ;Bࣛࣜ懃ar;楙loor;挊ightĀAV࣯ࣵrrow;憔ector;楎Āerँगeƀ;AVउऊऐ抣rrow;憤ector;楚iangleƀ;BEतथऩ抲ar;槏qual;抴pƀDTVषूौownVector;楑eeVector;楠ectorĀ;Bॖॗ憿ar;楘ectorĀ;B॥०憼ar;楒ightáΜs̀EFGLSTॾঋকঝঢভqualGreater;拚ullEqual;扦reater;扶ess;檡lantEqual;橽ilde;扲r;쀀𝔏Ā;eঽা拘ftarrow;懚idot;䄿ƀnpw৔ਖਛgȀLRlr৞৷ਂਐeftĀAR০৬rrow;柵ightArrow;柷ightArrow;柶eftĀarγਊightáοightáϊf;쀀𝕃erĀLRਢਬeftArrow;憙ightArrow;憘ƀchtਾੀੂòࡌ;憰rok;䅁;扪Ѐacefiosuਗ਼੝੠੷੼અઋ઎p;椅y;䐜Ādl੥੯iumSpace;恟lintrf;愳r;쀀𝔐nusPlus;戓pf;쀀𝕄cò੶;䎜ҀJacefostuણધભીଔଙඑ඗ඞcy;䐊cute;䅃ƀaey઴હાron;䅇dil;䅅;䐝ƀgswે૰଎ativeƀMTV૓૟૨ediumSpace;怋hiĀcn૦૘ë૙eryThiî૙tedĀGL૸ଆreaterGreateòٳessLesóੈLine;䀊r;쀀𝔑ȀBnptଢନଷ଺reak;恠BreakingSpace;䂠f;愕ڀ;CDEGHLNPRSTV୕ୖ୪୼஡௫ఄ౞಄ದ೘ൡඅ櫬Āou୛୤ngruent;扢pCap;扭oubleVerticalBar;戦ƀlqxஃஊ஛ement;戉ualĀ;Tஒஓ扠ilde;쀀≂̸ists;戄reater΀;EFGLSTஶஷ஽௉௓௘௥扯qual;扱ullEqual;쀀≧̸reater;쀀≫̸ess;批lantEqual;쀀⩾̸ilde;扵umpń௲௽ownHump;쀀≎̸qual;쀀≏̸eĀfsఊధtTriangleƀ;BEచఛడ拪ar;쀀⧏̸qual;括s̀;EGLSTవశ఼ౄోౘ扮qual;扰reater;扸ess;쀀≪̸lantEqual;쀀⩽̸ilde;扴estedĀGL౨౹reaterGreater;쀀⪢̸essLess;쀀⪡̸recedesƀ;ESಒಓಛ技qual;쀀⪯̸lantEqual;拠ĀeiಫಹverseElement;戌ghtTriangleƀ;BEೋೌ೒拫ar;쀀⧐̸qual;拭ĀquೝഌuareSuĀbp೨೹setĀ;E೰ೳ쀀⊏̸qual;拢ersetĀ;Eഃആ쀀⊐̸qual;拣ƀbcpഓതൎsetĀ;Eഛഞ쀀⊂⃒qual;抈ceedsȀ;ESTലള഻െ抁qual;쀀⪰̸lantEqual;拡ilde;쀀≿̸ersetĀ;E൘൛쀀⊃⃒qual;抉ildeȀ;EFT൮൯൵ൿ扁qual;扄ullEqual;扇ilde;扉erticalBar;戤cr;쀀𝒩ilde耻Ñ䃑;䎝܀Eacdfgmoprstuvලෂ෉෕ෛ෠෧෼ขภยา฿ไlig;䅒cute耻Ó䃓Āiy෎ීrc耻Ô䃔;䐞blac;䅐r;쀀𝔒rave耻Ò䃒ƀaei෮ෲ෶cr;䅌ga;䎩cron;䎟pf;쀀𝕆enCurlyĀDQฎบoubleQuote;怜uote;怘;橔Āclวฬr;쀀𝒪ash耻Ø䃘iŬื฼de耻Õ䃕es;樷ml耻Ö䃖erĀBP๋๠Āar๐๓r;怾acĀek๚๜;揞et;掴arenthesis;揜Ҁacfhilors๿ງຊຏຒດຝະ໼rtialD;戂y;䐟r;쀀𝔓i;䎦;䎠usMinus;䂱Āipຢອncareplanåڝf;愙Ȁ;eio຺ູ໠໤檻cedesȀ;EST່້໏໚扺qual;檯lantEqual;扼ilde;找me;怳Ādp໩໮uct;戏ortionĀ;aȥ໹l;戝Āci༁༆r;쀀𝒫;䎨ȀUfos༑༖༛༟OT耻\"䀢r;쀀𝔔pf;愚cr;쀀𝒬؀BEacefhiorsu༾གྷཇའཱིྦྷྪྭ႖ႩႴႾarr;椐G耻®䂮ƀcnrཎནབute;䅔g;柫rĀ;tཛྷཝ憠l;椖ƀaeyཧཬཱron;䅘dil;䅖;䐠Ā;vླྀཹ愜erseĀEUྂྙĀlq྇ྎement;戋uilibrium;懋pEquilibrium;楯r»ཹo;䎡ghtЀACDFTUVa࿁࿫࿳ဢဨၛႇϘĀnr࿆࿒gleBracket;柩rowƀ;BL࿜࿝࿡憒ar;懥eftArrow;懄eiling;按oǵ࿹\0စbleBracket;柧nǔည\0နeeVector;楝ectorĀ;Bဝသ懂ar;楕loor;挋Āerိ၃eƀ;AVဵံြ抢rrow;憦ector;楛iangleƀ;BEၐၑၕ抳ar;槐qual;抵pƀDTVၣၮၸownVector;楏eeVector;楜ectorĀ;Bႂႃ憾ar;楔ectorĀ;B႑႒懀ar;楓Āpuႛ႞f;愝ndImplies;楰ightarrow;懛ĀchႹႼr;愛;憱leDelayed;槴ڀHOacfhimoqstuფჱჷჽᄙᄞᅑᅖᅡᅧᆵᆻᆿĀCcჩხHcy;䐩y;䐨FTcy;䐬cute;䅚ʀ;aeiyᄈᄉᄎᄓᄗ檼ron;䅠dil;䅞rc;䅜;䐡r;쀀𝔖ortȀDLRUᄪᄴᄾᅉownArrow»ОeftArrow»࢚ightArrow»࿝pArrow;憑gma;䎣allCircle;战pf;쀀𝕊ɲᅭ\0\0ᅰt;戚areȀ;ISUᅻᅼᆉᆯ斡ntersection;抓uĀbpᆏᆞsetĀ;Eᆗᆘ抏qual;抑ersetĀ;Eᆨᆩ抐qual;抒nion;抔cr;쀀𝒮ar;拆ȀbcmpᇈᇛሉላĀ;sᇍᇎ拐etĀ;Eᇍᇕqual;抆ĀchᇠህeedsȀ;ESTᇭᇮᇴᇿ扻qual;檰lantEqual;扽ilde;承Tháྌ;我ƀ;esሒሓሣ拑rsetĀ;Eሜም抃qual;抇et»ሓրHRSacfhiorsሾቄ቉ቕ቞ቱቶኟዂወዑORN耻Þ䃞ADE;愢ĀHc቎ቒcy;䐋y;䐦Ābuቚቜ;䀉;䎤ƀaeyብቪቯron;䅤dil;䅢;䐢r;쀀𝔗Āeiቻ኉ǲኀ\0ኇefore;戴a;䎘Ācn኎ኘkSpace;쀀\u205F\u200ASpace;怉ldeȀ;EFTካኬኲኼ戼qual;扃ullEqual;扅ilde;扈pf;쀀𝕋ipleDot;惛Āctዖዛr;쀀𝒯rok;䅦ૡዷጎጚጦ\0ጬጱ\0\0\0\0\0ጸጽ፷ᎅ\0᏿ᐄᐊᐐĀcrዻጁute耻Ú䃚rĀ;oጇገ憟cir;楉rǣጓ\0጖y;䐎ve;䅬Āiyጞጣrc耻Û䃛;䐣blac;䅰r;쀀𝔘rave耻Ù䃙acr;䅪Ādiፁ፩erĀBPፈ፝Āarፍፐr;䁟acĀekፗፙ;揟et;掵arenthesis;揝onĀ;P፰፱拃lus;抎Āgp፻፿on;䅲f;쀀𝕌ЀADETadps᎕ᎮᎸᏄϨᏒᏗᏳrrowƀ;BDᅐᎠᎤar;椒ownArrow;懅ownArrow;憕quilibrium;楮eeĀ;AᏋᏌ报rrow;憥ownáϳerĀLRᏞᏨeftArrow;憖ightArrow;憗iĀ;lᏹᏺ䏒on;䎥ing;䅮cr;쀀𝒰ilde;䅨ml耻Ü䃜ҀDbcdefosvᐧᐬᐰᐳᐾᒅᒊᒐᒖash;披ar;櫫y;䐒ashĀ;lᐻᐼ抩;櫦Āerᑃᑅ;拁ƀbtyᑌᑐᑺar;怖Ā;iᑏᑕcalȀBLSTᑡᑥᑪᑴar;戣ine;䁼eparator;杘ilde;所ThinSpace;怊r;쀀𝔙pf;쀀𝕍cr;쀀𝒱dash;抪ʀcefosᒧᒬᒱᒶᒼirc;䅴dge;拀r;쀀𝔚pf;쀀𝕎cr;쀀𝒲Ȁfiosᓋᓐᓒᓘr;쀀𝔛;䎞pf;쀀𝕏cr;쀀𝒳ҀAIUacfosuᓱᓵᓹᓽᔄᔏᔔᔚᔠcy;䐯cy;䐇cy;䐮cute耻Ý䃝Āiyᔉᔍrc;䅶;䐫r;쀀𝔜pf;쀀𝕐cr;쀀𝒴ml;䅸ЀHacdefosᔵᔹᔿᕋᕏᕝᕠᕤcy;䐖cute;䅹Āayᕄᕉron;䅽;䐗ot;䅻ǲᕔ\0ᕛoWidtè૙a;䎖r;愨pf;愤cr;쀀𝒵௡ᖃᖊᖐ\0ᖰᖶᖿ\0\0\0\0ᗆᗛᗫᙟ᙭\0ᚕ᚛ᚲᚹ\0ᚾcute耻á䃡reve;䄃̀;Ediuyᖜᖝᖡᖣᖨᖭ戾;쀀∾̳;房rc耻â䃢te肻´̆;䐰lig耻æ䃦Ā;r²ᖺ;쀀𝔞rave耻à䃠ĀepᗊᗖĀfpᗏᗔsym;愵èᗓha;䎱ĀapᗟcĀclᗤᗧr;䄁g;樿ɤᗰ\0\0ᘊʀ;adsvᗺᗻᗿᘁᘇ戧nd;橕;橜lope;橘;橚΀;elmrszᘘᘙᘛᘞᘿᙏᙙ戠;榤e»ᘙsdĀ;aᘥᘦ戡ѡᘰᘲᘴᘶᘸᘺᘼᘾ;榨;榩;榪;榫;榬;榭;榮;榯tĀ;vᙅᙆ戟bĀ;dᙌᙍ抾;榝Āptᙔᙗh;戢»¹arr;捼Āgpᙣᙧon;䄅f;쀀𝕒΀;Eaeiop዁ᙻᙽᚂᚄᚇᚊ;橰cir;橯;扊d;手s;䀧roxĀ;e዁ᚒñᚃing耻å䃥ƀctyᚡᚦᚨr;쀀𝒶;䀪mpĀ;e዁ᚯñʈilde耻ã䃣ml耻ä䃤Āciᛂᛈoninôɲnt;樑ࠀNabcdefiklnoprsu᛭ᛱᜰ᜼ᝃᝈ᝸᝽០៦ᠹᡐᜍ᤽᥈ᥰot;櫭Ācrᛶ᜞kȀcepsᜀᜅᜍᜓong;扌psilon;䏶rime;怵imĀ;e᜚᜛戽q;拍Ŷᜢᜦee;抽edĀ;gᜬᜭ挅e»ᜭrkĀ;t፜᜷brk;掶Āoyᜁᝁ;䐱quo;怞ʀcmprtᝓ᝛ᝡᝤᝨausĀ;eĊĉptyv;榰séᜌnoõēƀahwᝯ᝱ᝳ;䎲;愶een;扬r;쀀𝔟g΀costuvwឍឝឳេ៕៛៞ƀaiuបពរðݠrc;旯p»፱ƀdptឤឨឭot;樀lus;樁imes;樂ɱឹ\0\0ើcup;樆ar;昅riangleĀdu៍្own;施p;斳plus;樄eåᑄåᒭarow;植ƀako៭ᠦᠵĀcn៲ᠣkƀlst៺֫᠂ozenge;槫riangleȀ;dlr᠒᠓᠘᠝斴own;斾eft;旂ight;斸k;搣Ʊᠫ\0ᠳƲᠯ\0ᠱ;斒;斑4;斓ck;斈ĀeoᠾᡍĀ;qᡃᡆ쀀=⃥uiv;쀀≡⃥t;挐Ȁptwxᡙᡞᡧᡬf;쀀𝕓Ā;tᏋᡣom»Ꮜtie;拈؀DHUVbdhmptuvᢅᢖᢪᢻᣗᣛᣬ᣿ᤅᤊᤐᤡȀLRlrᢎᢐᢒᢔ;敗;敔;敖;敓ʀ;DUduᢡᢢᢤᢦᢨ敐;敦;敩;敤;敧ȀLRlrᢳᢵᢷᢹ;敝;敚;敜;教΀;HLRhlrᣊᣋᣍᣏᣑᣓᣕ救;敬;散;敠;敫;敢;敟ox;槉ȀLRlrᣤᣦᣨᣪ;敕;敒;攐;攌ʀ;DUduڽ᣷᣹᣻᣽;敥;敨;攬;攴inus;抟lus;択imes;抠ȀLRlrᤙᤛᤝ᤟;敛;敘;攘;攔΀;HLRhlrᤰᤱᤳᤵᤷ᤻᤹攂;敪;敡;敞;攼;攤;攜Āevģ᥂bar耻¦䂦Ȁceioᥑᥖᥚᥠr;쀀𝒷mi;恏mĀ;e᜚᜜lƀ;bhᥨᥩᥫ䁜;槅sub;柈Ŭᥴ᥾lĀ;e᥹᥺怢t»᥺pƀ;Eeįᦅᦇ;檮Ā;qۜۛೡᦧ\0᧨ᨑᨕᨲ\0ᨷᩐ\0\0᪴\0\0᫁\0\0ᬡᬮ᭍᭒\0᯽\0ᰌƀcpr᦭ᦲ᧝ute;䄇̀;abcdsᦿᧀᧄ᧊᧕᧙戩nd;橄rcup;橉Āau᧏᧒p;橋p;橇ot;橀;쀀∩︀Āeo᧢᧥t;恁îړȀaeiu᧰᧻ᨁᨅǰ᧵\0᧸s;橍on;䄍dil耻ç䃧rc;䄉psĀ;sᨌᨍ橌m;橐ot;䄋ƀdmnᨛᨠᨦil肻¸ƭptyv;榲t脀¢;eᨭᨮ䂢räƲr;쀀𝔠ƀceiᨽᩀᩍy;䑇ckĀ;mᩇᩈ朓ark»ᩈ;䏇r΀;Ecefms᩟᩠ᩢᩫ᪤᪪᪮旋;槃ƀ;elᩩᩪᩭ䋆q;扗eɡᩴ\0\0᪈rrowĀlr᩼᪁eft;憺ight;憻ʀRSacd᪒᪔᪖᪚᪟»ཇ;擈st;抛irc;抚ash;抝nint;樐id;櫯cir;槂ubsĀ;u᪻᪼晣it»᪼ˬ᫇᫔᫺\0ᬊonĀ;eᫍᫎ䀺Ā;qÇÆɭ᫙\0\0᫢aĀ;t᫞᫟䀬;䁀ƀ;fl᫨᫩᫫戁îᅠeĀmx᫱᫶ent»᫩eóɍǧ᫾\0ᬇĀ;dኻᬂot;橭nôɆƀfryᬐᬔᬗ;쀀𝕔oäɔ脀©;sŕᬝr;愗Āaoᬥᬩrr;憵ss;朗Ācuᬲᬷr;쀀𝒸Ābpᬼ᭄Ā;eᭁᭂ櫏;櫑Ā;eᭉᭊ櫐;櫒dot;拯΀delprvw᭠᭬᭷ᮂᮬᯔ᯹arrĀlr᭨᭪;椸;椵ɰ᭲\0\0᭵r;拞c;拟arrĀ;p᭿ᮀ憶;椽̀;bcdosᮏᮐᮖᮡᮥᮨ截rcap;橈Āauᮛᮞp;橆p;橊ot;抍r;橅;쀀∪︀Ȁalrv᮵ᮿᯞᯣrrĀ;mᮼᮽ憷;椼yƀevwᯇᯔᯘqɰᯎ\0\0ᯒreã᭳uã᭵ee;拎edge;拏en耻¤䂤earrowĀlrᯮ᯳eft»ᮀight»ᮽeäᯝĀciᰁᰇoninôǷnt;戱lcty;挭ঀAHabcdefhijlorstuwz᰸᰻᰿ᱝᱩᱵᲊᲞᲬᲷ᳻᳿ᴍᵻᶑᶫᶻ᷆᷍rò΁ar;楥Ȁglrs᱈ᱍ᱒᱔ger;怠eth;愸òᄳhĀ;vᱚᱛ怐»ऊūᱡᱧarow;椏aã̕Āayᱮᱳron;䄏;䐴ƀ;ao̲ᱼᲄĀgrʿᲁr;懊tseq;橷ƀglmᲑᲔᲘ耻°䂰ta;䎴ptyv;榱ĀirᲣᲨsht;楿;쀀𝔡arĀlrᲳᲵ»ࣜ»သʀaegsv᳂͸᳖᳜᳠mƀ;oș᳊᳔ndĀ;ș᳑uit;晦amma;䏝in;拲ƀ;io᳧᳨᳸䃷de脀÷;o᳧ᳰntimes;拇nø᳷cy;䑒cɯᴆ\0\0ᴊrn;挞op;挍ʀlptuwᴘᴝᴢᵉᵕlar;䀤f;쀀𝕕ʀ;emps̋ᴭᴷᴽᵂqĀ;d͒ᴳot;扑inus;戸lus;戔quare;抡blebarwedgåúnƀadhᄮᵝᵧownarrowóᲃarpoonĀlrᵲᵶefôᲴighôᲶŢᵿᶅkaro÷གɯᶊ\0\0ᶎrn;挟op;挌ƀcotᶘᶣᶦĀryᶝᶡ;쀀𝒹;䑕l;槶rok;䄑Ādrᶰᶴot;拱iĀ;fᶺ᠖斿Āah᷀᷃ròЩaòྦangle;榦Āci᷒ᷕy;䑟grarr;柿ऀDacdefglmnopqrstuxḁḉḙḸոḼṉṡṾấắẽỡἪἷὄ὎὚ĀDoḆᴴoôᲉĀcsḎḔute耻é䃩ter;橮ȀaioyḢḧḱḶron;䄛rĀ;cḭḮ扖耻ê䃪lon;払;䑍ot;䄗ĀDrṁṅot;扒;쀀𝔢ƀ;rsṐṑṗ檚ave耻è䃨Ā;dṜṝ檖ot;檘Ȁ;ilsṪṫṲṴ檙nters;揧;愓Ā;dṹṺ檕ot;檗ƀapsẅẉẗcr;䄓tyƀ;svẒẓẕ戅et»ẓpĀ1;ẝẤĳạả;怄;怅怃ĀgsẪẬ;䅋p;怂ĀgpẴẸon;䄙f;쀀𝕖ƀalsỄỎỒrĀ;sỊị拕l;槣us;橱iƀ;lvỚớở䎵on»ớ;䏵ȀcsuvỪỳἋἣĀioữḱrc»Ḯɩỹ\0\0ỻíՈantĀglἂἆtr»ṝess»Ṻƀaeiἒ἖Ἒls;䀽st;扟vĀ;DȵἠD;橸parsl;槥ĀDaἯἳot;打rr;楱ƀcdiἾὁỸr;愯oô͒ĀahὉὋ;䎷耻ð䃰Āmrὓὗl耻ë䃫o;悬ƀcipὡὤὧl;䀡sôծĀeoὬὴctatioîՙnentialåչৡᾒ\0ᾞ\0ᾡᾧ\0\0ῆῌ\0ΐ\0ῦῪ\u2000\0\u2008⁚llingdotseñṄy;䑄male;晀ƀilrᾭᾳ῁lig;耀ﬃɩᾹ\0\0᾽g;耀ﬀig;耀ﬄ;쀀𝔣lig;耀ﬁlig;쀀fjƀaltῙ῜ῡt;晭ig;耀ﬂns;斱of;䆒ǰ΅\0ῳf;쀀𝕗ĀakֿῷĀ;vῼ´拔;櫙artint;樍Āao‌⁕Ācs‑⁒α‚‰‸⁅⁈\0⁐β•‥‧‪‬\0‮耻½䂽;慓耻¼䂼;慕;慙;慛Ƴ‴\0‶;慔;慖ʴ‾⁁\0\0⁃耻¾䂾;慗;慜5;慘ƶ⁌\0⁎;慚;慝8;慞l;恄wn;挢cr;쀀𝒻ࢀEabcdefgijlnorstv₂₉₟₥₰₴⃰⃵⃺⃿℃ℒℸ̗ℾ⅒↞Ā;lٍ₇;檌ƀcmpₐₕ₝ute;䇵maĀ;dₜ᳚䎳;檆reve;䄟Āiy₪₮rc;䄝;䐳ot;䄡Ȁ;lqsؾق₽⃉ƀ;qsؾٌ⃄lanô٥Ȁ;cdl٥⃒⃥⃕c;檩otĀ;o⃜⃝檀Ā;l⃢⃣檂;檄Ā;e⃪⃭쀀⋛︀s;檔r;쀀𝔤Ā;gٳ؛mel;愷cy;䑓Ȁ;Eajٚℌℎℐ;檒;檥;檤ȀEaesℛℝ℩ℴ;扩pĀ;p℣ℤ檊rox»ℤĀ;q℮ℯ檈Ā;q℮ℛim;拧pf;쀀𝕘Āci⅃ⅆr;愊mƀ;el٫ⅎ⅐;檎;檐茀>;cdlqr׮ⅠⅪⅮⅳⅹĀciⅥⅧ;檧r;橺ot;拗Par;榕uest;橼ʀadelsↄⅪ←ٖ↛ǰ↉\0↎proø₞r;楸qĀlqؿ↖lesó₈ií٫Āen↣↭rtneqq;쀀≩︀Å↪ԀAabcefkosy⇄⇇⇱⇵⇺∘∝∯≨≽ròΠȀilmr⇐⇔⇗⇛rsðᒄf»․ilôکĀdr⇠⇤cy;䑊ƀ;cwࣴ⇫⇯ir;楈;憭ar;意irc;䄥ƀalr∁∎∓rtsĀ;u∉∊晥it»∊lip;怦con;抹r;쀀𝔥sĀew∣∩arow;椥arow;椦ʀamopr∺∾≃≞≣rr;懿tht;戻kĀlr≉≓eftarrow;憩ightarrow;憪f;쀀𝕙bar;怕ƀclt≯≴≸r;쀀𝒽asè⇴rok;䄧Ābp⊂⊇ull;恃hen»ᱛૡ⊣\0⊪\0⊸⋅⋎\0⋕⋳\0\0⋸⌢⍧⍢⍿\0⎆⎪⎴cute耻í䃭ƀ;iyݱ⊰⊵rc耻î䃮;䐸Ācx⊼⊿y;䐵cl耻¡䂡ĀfrΟ⋉;쀀𝔦rave耻ì䃬Ȁ;inoܾ⋝⋩⋮Āin⋢⋦nt;樌t;戭fin;槜ta;愩lig;䄳ƀaop⋾⌚⌝ƀcgt⌅⌈⌗r;䄫ƀelpܟ⌏⌓inåގarôܠh;䄱f;抷ed;䆵ʀ;cfotӴ⌬⌱⌽⍁are;愅inĀ;t⌸⌹戞ie;槝doô⌙ʀ;celpݗ⍌⍐⍛⍡al;抺Āgr⍕⍙eróᕣã⍍arhk;樗rod;樼Ȁcgpt⍯⍲⍶⍻y;䑑on;䄯f;쀀𝕚a;䎹uest耻¿䂿Āci⎊⎏r;쀀𝒾nʀ;EdsvӴ⎛⎝⎡ӳ;拹ot;拵Ā;v⎦⎧拴;拳Ā;iݷ⎮lde;䄩ǫ⎸\0⎼cy;䑖l耻ï䃯̀cfmosu⏌⏗⏜⏡⏧⏵Āiy⏑⏕rc;䄵;䐹r;쀀𝔧ath;䈷pf;쀀𝕛ǣ⏬\0⏱r;쀀𝒿rcy;䑘kcy;䑔Ѐacfghjos␋␖␢␧␭␱␵␻ppaĀ;v␓␔䎺;䏰Āey␛␠dil;䄷;䐺r;쀀𝔨reen;䄸cy;䑅cy;䑜pf;쀀𝕜cr;쀀𝓀஀ABEHabcdefghjlmnoprstuv⑰⒁⒆⒍⒑┎┽╚▀♎♞♥♹♽⚚⚲⛘❝❨➋⟀⠁⠒ƀart⑷⑺⑼rò৆òΕail;椛arr;椎Ā;gঔ⒋;檋ar;楢ॣ⒥\0⒪\0⒱\0\0\0\0\0⒵Ⓔ\0ⓆⓈⓍ\0⓹ute;䄺mptyv;榴raîࡌbda;䎻gƀ;dlࢎⓁⓃ;榑åࢎ;檅uo耻«䂫rЀ;bfhlpst࢙ⓞⓦⓩ⓫⓮⓱⓵Ā;f࢝ⓣs;椟s;椝ë≒p;憫l;椹im;楳l;憢ƀ;ae⓿─┄檫il;椙Ā;s┉┊檭;쀀⪭︀ƀabr┕┙┝rr;椌rk;杲Āak┢┬cĀek┨┪;䁻;䁛Āes┱┳;榋lĀdu┹┻;榏;榍Ȁaeuy╆╋╖╘ron;䄾Ādi═╔il;䄼ìࢰâ┩;䐻Ȁcqrs╣╦╭╽a;椶uoĀ;rนᝆĀdu╲╷har;楧shar;楋h;憲ʀ;fgqs▋▌উ◳◿扤tʀahlrt▘▤▷◂◨rrowĀ;t࢙□aé⓶arpoonĀdu▯▴own»њp»०eftarrows;懇ightƀahs◍◖◞rrowĀ;sࣴࢧarpoonó྘quigarro÷⇰hreetimes;拋ƀ;qs▋ও◺lanôবʀ;cdgsব☊☍☝☨c;檨otĀ;o☔☕橿Ā;r☚☛檁;檃Ā;e☢☥쀀⋚︀s;檓ʀadegs☳☹☽♉♋pproøⓆot;拖qĀgq♃♅ôউgtò⒌ôছiíলƀilr♕࣡♚sht;楼;쀀𝔩Ā;Eজ♣;檑š♩♶rĀdu▲♮Ā;l॥♳;楪lk;斄cy;䑙ʀ;achtੈ⚈⚋⚑⚖rò◁orneòᴈard;楫ri;旺Āio⚟⚤dot;䅀ustĀ;a⚬⚭掰che»⚭ȀEaes⚻⚽⛉⛔;扨pĀ;p⛃⛄檉rox»⛄Ā;q⛎⛏檇Ā;q⛎⚻im;拦Ѐabnoptwz⛩⛴⛷✚✯❁❇❐Ānr⛮⛱g;柬r;懽rëࣁgƀlmr⛿✍✔eftĀar০✇ightá৲apsto;柼ightá৽parrowĀlr✥✩efô⓭ight;憬ƀafl✶✹✽r;榅;쀀𝕝us;樭imes;樴š❋❏st;戗áፎƀ;ef❗❘᠀旊nge»❘arĀ;l❤❥䀨t;榓ʀachmt❳❶❼➅➇ròࢨorneòᶌarĀ;d྘➃;業;怎ri;抿̀achiqt➘➝ੀ➢➮➻quo;怹r;쀀𝓁mƀ;egল➪➬;檍;檏Ābu┪➳oĀ;rฟ➹;怚rok;䅂萀<;cdhilqrࠫ⟒☹⟜⟠⟥⟪⟰Āci⟗⟙;檦r;橹reå◲mes;拉arr;楶uest;橻ĀPi⟵⟹ar;榖ƀ;ef⠀भ᠛旃rĀdu⠇⠍shar;楊har;楦Āen⠗⠡rtneqq;쀀≨︀Å⠞܀Dacdefhilnopsu⡀⡅⢂⢎⢓⢠⢥⢨⣚⣢⣤ઃ⣳⤂Dot;戺Ȁclpr⡎⡒⡣⡽r耻¯䂯Āet⡗⡙;時Ā;e⡞⡟朠se»⡟Ā;sျ⡨toȀ;dluျ⡳⡷⡻owîҌefôएðᏑker;斮Āoy⢇⢌mma;権;䐼ash;怔asuredangle»ᘦr;쀀𝔪o;愧ƀcdn⢯⢴⣉ro耻µ䂵Ȁ;acdᑤ⢽⣀⣄sôᚧir;櫰ot肻·Ƶusƀ;bd⣒ᤃ⣓戒Ā;uᴼ⣘;横ţ⣞⣡p;櫛ò−ðઁĀdp⣩⣮els;抧f;쀀𝕞Āct⣸⣽r;쀀𝓂pos»ᖝƀ;lm⤉⤊⤍䎼timap;抸ఀGLRVabcdefghijlmoprstuvw⥂⥓⥾⦉⦘⧚⧩⨕⨚⩘⩝⪃⪕⪤⪨⬄⬇⭄⭿⮮ⰴⱧⱼ⳩Āgt⥇⥋;쀀⋙̸Ā;v⥐௏쀀≫⃒ƀelt⥚⥲⥶ftĀar⥡⥧rrow;懍ightarrow;懎;쀀⋘̸Ā;v⥻ే쀀≪⃒ightarrow;懏ĀDd⦎⦓ash;抯ash;抮ʀbcnpt⦣⦧⦬⦱⧌la»˞ute;䅄g;쀀∠⃒ʀ;Eiop඄⦼⧀⧅⧈;쀀⩰̸d;쀀≋̸s;䅉roø඄urĀ;a⧓⧔普lĀ;s⧓ସǳ⧟\0⧣p肻\xA0ଷmpĀ;e௹ఀʀaeouy⧴⧾⨃⨐⨓ǰ⧹\0⧻;橃on;䅈dil;䅆ngĀ;dൾ⨊ot;쀀⩭̸p;橂;䐽ash;怓΀;Aadqsxஒ⨩⨭⨻⩁⩅⩐rr;懗rĀhr⨳⨶k;椤Ā;oᏲᏰot;쀀≐̸uiöୣĀei⩊⩎ar;椨í஘istĀ;s஠டr;쀀𝔫ȀEest௅⩦⩹⩼ƀ;qs஼⩭௡ƀ;qs஼௅⩴lanô௢ií௪Ā;rஶ⪁»ஷƀAap⪊⪍⪑rò⥱rr;憮ar;櫲ƀ;svྍ⪜ྌĀ;d⪡⪢拼;拺cy;䑚΀AEadest⪷⪺⪾⫂⫅⫶⫹rò⥦;쀀≦̸rr;憚r;急Ȁ;fqs఻⫎⫣⫯tĀar⫔⫙rro÷⫁ightarro÷⪐ƀ;qs఻⪺⫪lanôౕĀ;sౕ⫴»శiíౝĀ;rవ⫾iĀ;eచథiäඐĀpt⬌⬑f;쀀𝕟膀¬;in⬙⬚⬶䂬nȀ;Edvஉ⬤⬨⬮;쀀⋹̸ot;쀀⋵̸ǡஉ⬳⬵;拷;拶iĀ;vಸ⬼ǡಸ⭁⭃;拾;拽ƀaor⭋⭣⭩rȀ;ast୻⭕⭚⭟lleì୻l;쀀⫽⃥;쀀∂̸lint;樔ƀ;ceಒ⭰⭳uåಥĀ;cಘ⭸Ā;eಒ⭽ñಘȀAait⮈⮋⮝⮧rò⦈rrƀ;cw⮔⮕⮙憛;쀀⤳̸;쀀↝̸ghtarrow»⮕riĀ;eೋೖ΀chimpqu⮽⯍⯙⬄୸⯤⯯Ȁ;cerല⯆ഷ⯉uå൅;쀀𝓃ortɭ⬅\0\0⯖ará⭖mĀ;e൮⯟Ā;q൴൳suĀbp⯫⯭å೸åഋƀbcp⯶ⰑⰙȀ;Ees⯿ⰀഢⰄ抄;쀀⫅̸etĀ;eഛⰋqĀ;qണⰀcĀ;eലⰗñസȀ;EesⰢⰣൟⰧ抅;쀀⫆̸etĀ;e൘ⰮqĀ;qൠⰣȀgilrⰽⰿⱅⱇìௗlde耻ñ䃱çృiangleĀlrⱒⱜeftĀ;eచⱚñదightĀ;eೋⱥñ೗Ā;mⱬⱭ䎽ƀ;esⱴⱵⱹ䀣ro;愖p;怇ҀDHadgilrsⲏⲔⲙⲞⲣⲰⲶⳓⳣash;抭arr;椄p;쀀≍⃒ash;抬ĀetⲨⲬ;쀀≥⃒;쀀>⃒nfin;槞ƀAetⲽⳁⳅrr;椂;쀀≤⃒Ā;rⳊⳍ쀀<⃒ie;쀀⊴⃒ĀAtⳘⳜrr;椃rie;쀀⊵⃒im;쀀∼⃒ƀAan⳰⳴ⴂrr;懖rĀhr⳺⳽k;椣Ā;oᏧᏥear;椧ቓ᪕\0\0\0\0\0\0\0\0\0\0\0\0\0ⴭ\0ⴸⵈⵠⵥ⵲ⶄᬇ\0\0ⶍⶫ\0ⷈⷎ\0ⷜ⸙⸫⸾⹃Ācsⴱ᪗ute耻ó䃳ĀiyⴼⵅrĀ;c᪞ⵂ耻ô䃴;䐾ʀabios᪠ⵒⵗǈⵚlac;䅑v;樸old;榼lig;䅓Ācr⵩⵭ir;榿;쀀𝔬ͯ⵹\0\0⵼\0ⶂn;䋛ave耻ò䃲;槁Ābmⶈ෴ar;榵Ȁacitⶕ⶘ⶥⶨrò᪀Āir⶝ⶠr;榾oss;榻nå๒;槀ƀaeiⶱⶵⶹcr;䅍ga;䏉ƀcdnⷀⷅǍron;䎿;榶pf;쀀𝕠ƀaelⷔ⷗ǒr;榷rp;榹΀;adiosvⷪⷫⷮ⸈⸍⸐⸖戨rò᪆Ȁ;efmⷷⷸ⸂⸅橝rĀ;oⷾⷿ愴f»ⷿ耻ª䂪耻º䂺gof;抶r;橖lope;橗;橛ƀclo⸟⸡⸧ò⸁ash耻ø䃸l;折iŬⸯ⸴de耻õ䃵esĀ;aǛ⸺s;樶ml耻ö䃶bar;挽ૡ⹞\0⹽\0⺀⺝\0⺢⺹\0\0⻋ຜ\0⼓\0\0⼫⾼\0⿈rȀ;astЃ⹧⹲຅脀¶;l⹭⹮䂶leìЃɩ⹸\0\0⹻m;櫳;櫽y;䐿rʀcimpt⺋⺏⺓ᡥ⺗nt;䀥od;䀮il;怰enk;怱r;쀀𝔭ƀimo⺨⺰⺴Ā;v⺭⺮䏆;䏕maô੶ne;明ƀ;tv⺿⻀⻈䏀chfork»´;䏖Āau⻏⻟nĀck⻕⻝kĀ;h⇴⻛;愎ö⇴sҀ;abcdemst⻳⻴ᤈ⻹⻽⼄⼆⼊⼎䀫cir;樣ir;樢Āouᵀ⼂;樥;橲n肻±ຝim;樦wo;樧ƀipu⼙⼠⼥ntint;樕f;쀀𝕡nd耻£䂣Ԁ;Eaceinosu່⼿⽁⽄⽇⾁⾉⾒⽾⾶;檳p;檷uå໙Ā;c໎⽌̀;acens່⽙⽟⽦⽨⽾pproø⽃urlyeñ໙ñ໎ƀaes⽯⽶⽺pprox;檹qq;檵im;拨iíໟmeĀ;s⾈ຮ怲ƀEas⽸⾐⽺ð⽵ƀdfp໬⾙⾯ƀals⾠⾥⾪lar;挮ine;挒urf;挓Ā;t໻⾴ï໻rel;抰Āci⿀⿅r;쀀𝓅;䏈ncsp;怈̀fiopsu⿚⋢⿟⿥⿫⿱r;쀀𝔮pf;쀀𝕢rime;恗cr;쀀𝓆ƀaeo⿸〉〓tĀei⿾々rnionóڰnt;樖stĀ;e【】䀿ñἙô༔઀ABHabcdefhilmnoprstux぀けさすムㄎㄫㅇㅢㅲㆎ㈆㈕㈤㈩㉘㉮㉲㊐㊰㊷ƀartぇおがròႳòϝail;検aròᱥar;楤΀cdenqrtとふへみわゔヌĀeuねぱ;쀀∽̱te;䅕iãᅮmptyv;榳gȀ;del࿑らるろ;榒;榥å࿑uo耻»䂻rր;abcfhlpstw࿜ガクシスゼゾダッデナp;極Ā;f࿠ゴs;椠;椳s;椞ë≝ð✮l;楅im;楴l;憣;憝Āaiパフil;椚oĀ;nホボ戶aló༞ƀabrョリヮrò៥rk;杳ĀakンヽcĀekヹ・;䁽;䁝Āes㄂㄄;榌lĀduㄊㄌ;榎;榐Ȁaeuyㄗㄜㄧㄩron;䅙Ādiㄡㄥil;䅗ì࿲âヺ;䑀Ȁclqsㄴㄷㄽㅄa;椷dhar;楩uoĀ;rȎȍh;憳ƀacgㅎㅟངlȀ;ipsླྀㅘㅛႜnåႻarôྩt;断ƀilrㅩဣㅮsht;楽;쀀𝔯ĀaoㅷㆆrĀduㅽㅿ»ѻĀ;l႑ㆄ;楬Ā;vㆋㆌ䏁;䏱ƀgns㆕ㇹㇼht̀ahlrstㆤㆰ㇂㇘㇤㇮rrowĀ;t࿜ㆭaéトarpoonĀduㆻㆿowîㅾp»႒eftĀah㇊㇐rrowó࿪arpoonóՑightarrows;應quigarro÷ニhreetimes;拌g;䋚ingdotseñἲƀahm㈍㈐㈓rò࿪aòՑ;怏oustĀ;a㈞㈟掱che»㈟mid;櫮Ȁabpt㈲㈽㉀㉒Ānr㈷㈺g;柭r;懾rëဃƀafl㉇㉊㉎r;榆;쀀𝕣us;樮imes;樵Āap㉝㉧rĀ;g㉣㉤䀩t;榔olint;樒arò㇣Ȁachq㉻㊀Ⴜ㊅quo;怺r;쀀𝓇Ābu・㊊oĀ;rȔȓƀhir㊗㊛㊠reåㇸmes;拊iȀ;efl㊪ၙᠡ㊫方tri;槎luhar;楨;愞ൡ㋕㋛㋟㌬㌸㍱\0㍺㎤\0\0㏬㏰\0㐨㑈㑚㒭㒱㓊㓱\0㘖\0\0㘳cute;䅛quï➺Ԁ;Eaceinpsyᇭ㋳㋵㋿㌂㌋㌏㌟㌦㌩;檴ǰ㋺\0㋼;檸on;䅡uåᇾĀ;dᇳ㌇il;䅟rc;䅝ƀEas㌖㌘㌛;檶p;檺im;择olint;樓iíሄ;䑁otƀ;be㌴ᵇ㌵担;橦΀Aacmstx㍆㍊㍗㍛㍞㍣㍭rr;懘rĀhr㍐㍒ë∨Ā;oਸ਼਴t耻§䂧i;䀻war;椩mĀin㍩ðnuóñt;朶rĀ;o㍶⁕쀀𝔰Ȁacoy㎂㎆㎑㎠rp;景Āhy㎋㎏cy;䑉;䑈rtɭ㎙\0\0㎜iäᑤaraì⹯耻­䂭Āgm㎨㎴maƀ;fv㎱㎲㎲䏃;䏂Ѐ;deglnprካ㏅㏉㏎㏖㏞㏡㏦ot;橪Ā;q኱ኰĀ;E㏓㏔檞;檠Ā;E㏛㏜檝;檟e;扆lus;樤arr;楲aròᄽȀaeit㏸㐈㐏㐗Āls㏽㐄lsetmé㍪hp;樳parsl;槤Ādlᑣ㐔e;挣Ā;e㐜㐝檪Ā;s㐢㐣檬;쀀⪬︀ƀflp㐮㐳㑂tcy;䑌Ā;b㐸㐹䀯Ā;a㐾㐿槄r;挿f;쀀𝕤aĀdr㑍ЂesĀ;u㑔㑕晠it»㑕ƀcsu㑠㑹㒟Āau㑥㑯pĀ;sᆈ㑫;쀀⊓︀pĀ;sᆴ㑵;쀀⊔︀uĀbp㑿㒏ƀ;esᆗᆜ㒆etĀ;eᆗ㒍ñᆝƀ;esᆨᆭ㒖etĀ;eᆨ㒝ñᆮƀ;afᅻ㒦ְrť㒫ֱ»ᅼaròᅈȀcemt㒹㒾㓂㓅r;쀀𝓈tmîñiì㐕aræᆾĀar㓎㓕rĀ;f㓔ឿ昆Āan㓚㓭ightĀep㓣㓪psiloîỠhé⺯s»⡒ʀbcmnp㓻㕞ሉ㖋㖎Ҁ;Edemnprs㔎㔏㔑㔕㔞㔣㔬㔱㔶抂;櫅ot;檽Ā;dᇚ㔚ot;櫃ult;櫁ĀEe㔨㔪;櫋;把lus;檿arr;楹ƀeiu㔽㕒㕕tƀ;en㔎㕅㕋qĀ;qᇚ㔏eqĀ;q㔫㔨m;櫇Ābp㕚㕜;櫕;櫓c̀;acensᇭ㕬㕲㕹㕻㌦pproø㋺urlyeñᇾñᇳƀaes㖂㖈㌛pproø㌚qñ㌗g;晪ڀ123;Edehlmnps㖩㖬㖯ሜ㖲㖴㗀㗉㗕㗚㗟㗨㗭耻¹䂹耻²䂲耻³䂳;櫆Āos㖹㖼t;檾ub;櫘Ā;dሢ㗅ot;櫄sĀou㗏㗒l;柉b;櫗arr;楻ult;櫂ĀEe㗤㗦;櫌;抋lus;櫀ƀeiu㗴㘉㘌tƀ;enሜ㗼㘂qĀ;qሢ㖲eqĀ;q㗧㗤m;櫈Ābp㘑㘓;櫔;櫖ƀAan㘜㘠㘭rr;懙rĀhr㘦㘨ë∮Ā;oਫ਩war;椪lig耻ß䃟௡㙑㙝㙠ዎ㙳㙹\0㙾㛂\0\0\0\0\0㛛㜃\0㜉㝬\0\0\0㞇ɲ㙖\0\0㙛get;挖;䏄rë๟ƀaey㙦㙫㙰ron;䅥dil;䅣;䑂lrec;挕r;쀀𝔱Ȁeiko㚆㚝㚵㚼ǲ㚋\0㚑eĀ4fኄኁaƀ;sv㚘㚙㚛䎸ym;䏑Ācn㚢㚲kĀas㚨㚮pproø዁im»ኬsðኞĀas㚺㚮ð዁rn耻þ䃾Ǭ̟㛆⋧es膀×;bd㛏㛐㛘䃗Ā;aᤏ㛕r;樱;樰ƀeps㛡㛣㜀á⩍Ȁ;bcf҆㛬㛰㛴ot;挶ir;櫱Ā;o㛹㛼쀀𝕥rk;櫚á㍢rime;怴ƀaip㜏㜒㝤dåቈ΀adempst㜡㝍㝀㝑㝗㝜㝟ngleʀ;dlqr㜰㜱㜶㝀㝂斵own»ᶻeftĀ;e⠀㜾ñम;扜ightĀ;e㊪㝋ñၚot;旬inus;樺lus;樹b;槍ime;樻ezium;揢ƀcht㝲㝽㞁Āry㝷㝻;쀀𝓉;䑆cy;䑛rok;䅧Āio㞋㞎xô᝷headĀlr㞗㞠eftarro÷ࡏightarrow»ཝऀAHabcdfghlmoprstuw㟐㟓㟗㟤㟰㟼㠎㠜㠣㠴㡑㡝㡫㢩㣌㣒㣪㣶ròϭar;楣Ācr㟜㟢ute耻ú䃺òᅐrǣ㟪\0㟭y;䑞ve;䅭Āiy㟵㟺rc耻û䃻;䑃ƀabh㠃㠆㠋ròᎭlac;䅱aòᏃĀir㠓㠘sht;楾;쀀𝔲rave耻ù䃹š㠧㠱rĀlr㠬㠮»ॗ»ႃlk;斀Āct㠹㡍ɯ㠿\0\0㡊rnĀ;e㡅㡆挜r»㡆op;挏ri;旸Āal㡖㡚cr;䅫肻¨͉Āgp㡢㡦on;䅳f;쀀𝕦̀adhlsuᅋ㡸㡽፲㢑㢠ownáᎳarpoonĀlr㢈㢌efô㠭ighô㠯iƀ;hl㢙㢚㢜䏅»ᏺon»㢚parrows;懈ƀcit㢰㣄㣈ɯ㢶\0\0㣁rnĀ;e㢼㢽挝r»㢽op;挎ng;䅯ri;旹cr;쀀𝓊ƀdir㣙㣝㣢ot;拰lde;䅩iĀ;f㜰㣨»᠓Āam㣯㣲rò㢨l耻ü䃼angle;榧ހABDacdeflnoprsz㤜㤟㤩㤭㦵㦸㦽㧟㧤㧨㧳㧹㧽㨁㨠ròϷarĀ;v㤦㤧櫨;櫩asèϡĀnr㤲㤷grt;榜΀eknprst㓣㥆㥋㥒㥝㥤㦖appá␕othinçẖƀhir㓫⻈㥙opô⾵Ā;hᎷ㥢ïㆍĀiu㥩㥭gmá㎳Ābp㥲㦄setneqĀ;q㥽㦀쀀⊊︀;쀀⫋︀setneqĀ;q㦏㦒쀀⊋︀;쀀⫌︀Āhr㦛㦟etá㚜iangleĀlr㦪㦯eft»थight»ၑy;䐲ash»ံƀelr㧄㧒㧗ƀ;beⷪ㧋㧏ar;抻q;扚lip;拮Ābt㧜ᑨaòᑩr;쀀𝔳tré㦮suĀbp㧯㧱»ജ»൙pf;쀀𝕧roð໻tré㦴Ācu㨆㨋r;쀀𝓋Ābp㨐㨘nĀEe㦀㨖»㥾nĀEe㦒㨞»㦐igzag;榚΀cefoprs㨶㨻㩖㩛㩔㩡㩪irc;䅵Ādi㩀㩑Ābg㩅㩉ar;機eĀ;qᗺ㩏;扙erp;愘r;쀀𝔴pf;쀀𝕨Ā;eᑹ㩦atèᑹcr;쀀𝓌ૣណ㪇\0㪋\0㪐㪛\0\0㪝㪨㪫㪯\0\0㫃㫎\0㫘ៜ៟tré៑r;쀀𝔵ĀAa㪔㪗ròσrò৶;䎾ĀAa㪡㪤ròθrò৫að✓is;拻ƀdptឤ㪵㪾Āfl㪺ឩ;쀀𝕩imåឲĀAa㫇㫊ròώròਁĀcq㫒ីr;쀀𝓍Āpt៖㫜ré។Ѐacefiosu㫰㫽㬈㬌㬑㬕㬛㬡cĀuy㫶㫻te耻ý䃽;䑏Āiy㬂㬆rc;䅷;䑋n耻¥䂥r;쀀𝔶cy;䑗pf;쀀𝕪cr;쀀𝓎Ācm㬦㬩y;䑎l耻ÿ䃿Ԁacdefhiosw㭂㭈㭔㭘㭤㭩㭭㭴㭺㮀cute;䅺Āay㭍㭒ron;䅾;䐷ot;䅼Āet㭝㭡træᕟa;䎶r;쀀𝔷cy;䐶grarr;懝pf;쀀𝕫cr;쀀𝓏Ājn㮅㮇;怍j;怌".split("").map(t => t.charCodeAt(0)));
var _Sn = new Map([[0, 65533], [128, 8364], [130, 8218], [131, 402], [132, 8222], [133, 8230], [134, 8224], [135, 8225], [136, 710], [137, 8240], [138, 352], [139, 8249], [140, 338], [142, 381], [145, 8216], [146, 8217], [147, 8220], [148, 8221], [149, 8226], [150, 8211], [151, 8212], [152, 732], [153, 8482], [154, 353], [155, 8250], [156, 339], [158, 382], [159, 376]]);
function qRe(t) {
  var e;
  return t >= 55296 && t <= 57343 || t > 1114111 ? 65533 : (e = _Sn.get(t)) !== null && e !== void 0 ? e : t;
}
var Ho;
(function (t) {
  t[t.NUM = 35] = "NUM", t[t.SEMI = 59] = "SEMI", t[t.EQUALS = 61] = "EQUALS", t[t.ZERO = 48] = "ZERO", t[t.NINE = 57] = "NINE", t[t.LOWER_A = 97] = "LOWER_A", t[t.LOWER_F = 102] = "LOWER_F", t[t.LOWER_X = 120] = "LOWER_X", t[t.LOWER_Z = 122] = "LOWER_Z", t[t.UPPER_A = 65] = "UPPER_A", t[t.UPPER_F = 70] = "UPPER_F", t[t.UPPER_Z = 90] = "UPPER_Z";
})(Ho || (Ho = {}));
var vSn = 32;
var d7;
(function (t) {
  t[t.VALUE_LENGTH = 49152] = "VALUE_LENGTH", t[t.BRANCH_LENGTH = 16256] = "BRANCH_LENGTH", t[t.JUMP_TABLE = 127] = "JUMP_TABLE";
})(d7 || (d7 = {}));
function jRe(t) {
  return t >= Ho.ZERO && t <= Ho.NINE;
}
function ISn(t) {
  return t >= Ho.UPPER_A && t <= Ho.UPPER_F || t >= Ho.LOWER_A && t <= Ho.LOWER_F;
}
function SSn(t) {
  return t >= Ho.UPPER_A && t <= Ho.UPPER_Z || t >= Ho.LOWER_A && t <= Ho.LOWER_Z || jRe(t);
}
function wSn(t) {
  return t === Ho.EQUALS || SSn(t);
}
var jo;
(function (t) {
  t[t.EntityStart = 0] = "EntityStart", t[t.NumericStart = 1] = "NumericStart", t[t.NumericDecimal = 2] = "NumericDecimal", t[t.NumericHex = 3] = "NumericHex", t[t.NamedEntity = 4] = "NamedEntity";
})(jo || (jo = {}));
var tm;
(function (t) {
  t[t.Legacy = 0] = "Legacy", t[t.Strict = 1] = "Strict", t[t.Attribute = 2] = "Attribute";
})(tm || (tm = {}));
var ZK = class {
  constructor(e, r, n) {
    this.decodeTree = e, this.emitCodePoint = r, this.errors = n, this.state = jo.EntityStart, this.consumed = 1, this.result = 0, this.treeIndex = 0, this.excess = 1, this.decodeMode = tm.Strict;
  }
  startEntity(e) {
    this.decodeMode = e, this.state = jo.EntityStart, this.result = 0, this.treeIndex = 0, this.excess = 1, this.consumed = 1;
  }
  write(e, r) {
    switch (this.state) {
      case jo.EntityStart:
        return e.charCodeAt(r) === Ho.NUM ? (this.state = jo.NumericStart, this.consumed += 1, this.stateNumericStart(e, r + 1)) : (this.state = jo.NamedEntity, this.stateNamedEntity(e, r));
      case jo.NumericStart:
        return this.stateNumericStart(e, r);
      case jo.NumericDecimal:
        return this.stateNumericDecimal(e, r);
      case jo.NumericHex:
        return this.stateNumericHex(e, r);
      case jo.NamedEntity:
        return this.stateNamedEntity(e, r);
    }
  }
  stateNumericStart(e, r) {
    return r >= e.length ? -1 : (e.charCodeAt(r) | vSn) === Ho.LOWER_X ? (this.state = jo.NumericHex, this.consumed += 1, this.stateNumericHex(e, r + 1)) : (this.state = jo.NumericDecimal, this.stateNumericDecimal(e, r));
  }
  addToNumericResult(e, r, n, i) {
    if (r !== n) {
      let s = n - r;
      this.result = this.result * Math.pow(i, s) + Number.parseInt(e.substr(r, s), i), this.consumed += s;
    }
  }
  stateNumericHex(e, r) {
    let n = r;
    for (; r < e.length;) {
      let i = e.charCodeAt(r);
      if (jRe(i) || ISn(i)) r += 1;else return this.addToNumericResult(e, n, r, 16), this.emitNumericEntity(i, 3);
    }
    return this.addToNumericResult(e, n, r, 16), -1;
  }
  stateNumericDecimal(e, r) {
    let n = r;
    for (; r < e.length;) {
      let i = e.charCodeAt(r);
      if (jRe(i)) r += 1;else return this.addToNumericResult(e, n, r, 10), this.emitNumericEntity(i, 2);
    }
    return this.addToNumericResult(e, n, r, 10), -1;
  }
  emitNumericEntity(e, r) {
    var n;
    if (this.consumed <= r) return (n = this.errors) === null || n === void 0 || n.absenceOfDigitsInNumericCharacterReference(this.consumed), 0;
    if (e === Ho.SEMI) this.consumed += 1;else if (this.decodeMode === tm.Strict) return 0;
    return this.emitCodePoint(qRe(this.result), this.consumed), this.errors && (e !== Ho.SEMI && this.errors.missingSemicolonAfterCharacterReference(), this.errors.validateNumericCharacterReference(this.result)), this.consumed;
  }
  stateNamedEntity(e, r) {
    let {
        decodeTree: n
      } = this,
      i = n[this.treeIndex],
      s = (i & d7.VALUE_LENGTH) >> 14;
    for (; r < e.length; r++, this.excess++) {
      let a = e.charCodeAt(r);
      if (this.treeIndex = CSn(n, i, this.treeIndex + Math.max(1, s), a), this.treeIndex < 0) return this.result === 0 || this.decodeMode === tm.Attribute && (s === 0 || wSn(a)) ? 0 : this.emitNotTerminatedNamedEntity();
      if (i = n[this.treeIndex], s = (i & d7.VALUE_LENGTH) >> 14, s !== 0) {
        if (a === Ho.SEMI) return this.emitNamedEntityData(this.treeIndex, s, this.consumed + this.excess);
        this.decodeMode !== tm.Strict && (this.result = this.treeIndex, this.consumed += this.excess, this.excess = 0);
      }
    }
    return -1;
  }
  emitNotTerminatedNamedEntity() {
    var e;
    let {
        result: r,
        decodeTree: n
      } = this,
      i = (n[r] & d7.VALUE_LENGTH) >> 14;
    return this.emitNamedEntityData(r, i, this.consumed), (e = this.errors) === null || e === void 0 || e.missingSemicolonAfterCharacterReference(), this.consumed;
  }
  emitNamedEntityData(e, r, n) {
    let {
      decodeTree: i
    } = this;
    return this.emitCodePoint(r === 1 ? i[e] & ~d7.VALUE_LENGTH : i[e + 1], n), r === 3 && this.emitCodePoint(i[e + 2], n), n;
  }
  end() {
    var e;
    switch (this.state) {
      case jo.NamedEntity:
        return this.result !== 0 && (this.decodeMode !== tm.Attribute || this.result === this.treeIndex) ? this.emitNotTerminatedNamedEntity() : 0;
      case jo.NumericDecimal:
        return this.emitNumericEntity(0, 2);
      case jo.NumericHex:
        return this.emitNumericEntity(0, 3);
      case jo.NumericStart:
        return (e = this.errors) === null || e === void 0 || e.absenceOfDigitsInNumericCharacterReference(this.consumed), 0;
      case jo.EntityStart:
        return 0;
    }
  }
};
function CSn(t, e, r, n) {
  let i = (e & d7.BRANCH_LENGTH) >> 7,
    s = e & d7.JUMP_TABLE;
  if (i === 0) return s !== 0 && n === s ? r : -1;
  if (s) {
    let c = n - s;
    return c < 0 || c >= i ? -1 : t[r + c] - 1;
  }
  let a = r,
    o = a + i - 1;
  for (; a <= o;) {
    let c = a + o >>> 1,
      u = t[c];
    if (u < n) a = c + 1;else if (u > n) o = c - 1;else return t[c + i];
  }
  return -1;
}
var eW = {};
ui(eW, {
  ATTRS: () => rm,
  DOCUMENT_MODE: () => Ac,
  NS: () => rt,
  NUMBERED_HEADERS: () => zS,
  SPECIAL_ELEMENTS: () => HRe,
  TAG_ID: () => B,
  TAG_NAMES: () => Be,
  getTagID: () => f7,
  hasUnescapedText: () => VRe
});
var rt;
(function (t) {
  t.HTML = "http://www.w3.org/1999/xhtml", t.MATHML = "http://www.w3.org/1998/Math/MathML", t.SVG = "http://www.w3.org/2000/svg", t.XLINK = "http://www.w3.org/1999/xlink", t.XML = "http://www.w3.org/XML/1998/namespace", t.XMLNS = "http://www.w3.org/2000/xmlns/";
})(rt || (rt = {}));
var rm;
(function (t) {
  t.TYPE = "type", t.ACTION = "action", t.ENCODING = "encoding", t.PROMPT = "prompt", t.NAME = "name", t.COLOR = "color", t.FACE = "face", t.SIZE = "size";
})(rm || (rm = {}));
var Ac;
(function (t) {
  t.NO_QUIRKS = "no-quirks", t.QUIRKS = "quirks", t.LIMITED_QUIRKS = "limited-quirks";
})(Ac || (Ac = {}));
var Be;
(function (t) {
  t.A = "a", t.ADDRESS = "address", t.ANNOTATION_XML = "annotation-xml", t.APPLET = "applet", t.AREA = "area", t.ARTICLE = "article", t.ASIDE = "aside", t.B = "b", t.BASE = "base", t.BASEFONT = "basefont", t.BGSOUND = "bgsound", t.BIG = "big", t.BLOCKQUOTE = "blockquote", t.BODY = "body", t.BR = "br", t.BUTTON = "button", t.CAPTION = "caption", t.CENTER = "center", t.CODE = "code", t.COL = "col", t.COLGROUP = "colgroup", t.DD = "dd", t.DESC = "desc", t.DETAILS = "details", t.DIALOG = "dialog", t.DIR = "dir", t.DIV = "div", t.DL = "dl", t.DT = "dt", t.EM = "em", t.EMBED = "embed", t.FIELDSET = "fieldset", t.FIGCAPTION = "figcaption", t.FIGURE = "figure", t.FONT = "font", t.FOOTER = "footer", t.FOREIGN_OBJECT = "foreignObject", t.FORM = "form", t.FRAME = "frame", t.FRAMESET = "frameset", t.H1 = "h1", t.H2 = "h2", t.H3 = "h3", t.H4 = "h4", t.H5 = "h5", t.H6 = "h6", t.HEAD = "head", t.HEADER = "header", t.HGROUP = "hgroup", t.HR = "hr", t.HTML = "html", t.I = "i", t.IMG = "img", t.IMAGE = "image", t.INPUT = "input", t.IFRAME = "iframe", t.KEYGEN = "keygen", t.LABEL = "label", t.LI = "li", t.LINK = "link", t.LISTING = "listing", t.MAIN = "main", t.MALIGNMARK = "malignmark", t.MARQUEE = "marquee", t.MATH = "math", t.MENU = "menu", t.META = "meta", t.MGLYPH = "mglyph", t.MI = "mi", t.MO = "mo", t.MN = "mn", t.MS = "ms", t.MTEXT = "mtext", t.NAV = "nav", t.NOBR = "nobr", t.NOFRAMES = "noframes", t.NOEMBED = "noembed", t.NOSCRIPT = "noscript", t.OBJECT = "object", t.OL = "ol", t.OPTGROUP = "optgroup", t.OPTION = "option", t.P = "p", t.PARAM = "param", t.PLAINTEXT = "plaintext", t.PRE = "pre", t.RB = "rb", t.RP = "rp", t.RT = "rt", t.RTC = "rtc", t.RUBY = "ruby", t.S = "s", t.SCRIPT = "script", t.SEARCH = "search", t.SECTION = "section", t.SELECT = "select", t.SOURCE = "source", t.SMALL = "small", t.SPAN = "span", t.STRIKE = "strike", t.STRONG = "strong", t.STYLE = "style", t.SUB = "sub", t.SUMMARY = "summary", t.SUP = "sup", t.TABLE = "table", t.TBODY = "tbody", t.TEMPLATE = "template", t.TEXTAREA = "textarea", t.TFOOT = "tfoot", t.TD = "td", t.TH = "th", t.THEAD = "thead", t.TITLE = "title", t.TR = "tr", t.TRACK = "track", t.TT = "tt", t.U = "u", t.UL = "ul", t.SVG = "svg", t.VAR = "var", t.WBR = "wbr", t.XMP = "xmp";
})(Be || (Be = {}));
var B;
(function (t) {
  t[t.UNKNOWN = 0] = "UNKNOWN", t[t.A = 1] = "A", t[t.ADDRESS = 2] = "ADDRESS", t[t.ANNOTATION_XML = 3] = "ANNOTATION_XML", t[t.APPLET = 4] = "APPLET", t[t.AREA = 5] = "AREA", t[t.ARTICLE = 6] = "ARTICLE", t[t.ASIDE = 7] = "ASIDE", t[t.B = 8] = "B", t[t.BASE = 9] = "BASE", t[t.BASEFONT = 10] = "BASEFONT", t[t.BGSOUND = 11] = "BGSOUND", t[t.BIG = 12] = "BIG", t[t.BLOCKQUOTE = 13] = "BLOCKQUOTE", t[t.BODY = 14] = "BODY", t[t.BR = 15] = "BR", t[t.BUTTON = 16] = "BUTTON", t[t.CAPTION = 17] = "CAPTION", t[t.CENTER = 18] = "CENTER", t[t.CODE = 19] = "CODE", t[t.COL = 20] = "COL", t[t.COLGROUP = 21] = "COLGROUP", t[t.DD = 22] = "DD", t[t.DESC = 23] = "DESC", t[t.DETAILS = 24] = "DETAILS", t[t.DIALOG = 25] = "DIALOG", t[t.DIR = 26] = "DIR", t[t.DIV = 27] = "DIV", t[t.DL = 28] = "DL", t[t.DT = 29] = "DT", t[t.EM = 30] = "EM", t[t.EMBED = 31] = "EMBED", t[t.FIELDSET = 32] = "FIELDSET", t[t.FIGCAPTION = 33] = "FIGCAPTION", t[t.FIGURE = 34] = "FIGURE", t[t.FONT = 35] = "FONT", t[t.FOOTER = 36] = "FOOTER", t[t.FOREIGN_OBJECT = 37] = "FOREIGN_OBJECT", t[t.FORM = 38] = "FORM", t[t.FRAME = 39] = "FRAME", t[t.FRAMESET = 40] = "FRAMESET", t[t.H1 = 41] = "H1", t[t.H2 = 42] = "H2", t[t.H3 = 43] = "H3", t[t.H4 = 44] = "H4", t[t.H5 = 45] = "H5", t[t.H6 = 46] = "H6", t[t.HEAD = 47] = "HEAD", t[t.HEADER = 48] = "HEADER", t[t.HGROUP = 49] = "HGROUP", t[t.HR = 50] = "HR", t[t.HTML = 51] = "HTML", t[t.I = 52] = "I", t[t.IMG = 53] = "IMG", t[t.IMAGE = 54] = "IMAGE", t[t.INPUT = 55] = "INPUT", t[t.IFRAME = 56] = "IFRAME", t[t.KEYGEN = 57] = "KEYGEN", t[t.LABEL = 58] = "LABEL", t[t.LI = 59] = "LI", t[t.LINK = 60] = "LINK", t[t.LISTING = 61] = "LISTING", t[t.MAIN = 62] = "MAIN", t[t.MALIGNMARK = 63] = "MALIGNMARK", t[t.MARQUEE = 64] = "MARQUEE", t[t.MATH = 65] = "MATH", t[t.MENU = 66] = "MENU", t[t.META = 67] = "META", t[t.MGLYPH = 68] = "MGLYPH", t[t.MI = 69] = "MI", t[t.MO = 70] = "MO", t[t.MN = 71] = "MN", t[t.MS = 72] = "MS", t[t.MTEXT = 73] = "MTEXT", t[t.NAV = 74] = "NAV", t[t.NOBR = 75] = "NOBR", t[t.NOFRAMES = 76] = "NOFRAMES", t[t.NOEMBED = 77] = "NOEMBED", t[t.NOSCRIPT = 78] = "NOSCRIPT", t[t.OBJECT = 79] = "OBJECT", t[t.OL = 80] = "OL", t[t.OPTGROUP = 81] = "OPTGROUP", t[t.OPTION = 82] = "OPTION", t[t.P = 83] = "P", t[t.PARAM = 84] = "PARAM", t[t.PLAINTEXT = 85] = "PLAINTEXT", t[t.PRE = 86] = "PRE", t[t.RB = 87] = "RB", t[t.RP = 88] = "RP", t[t.RT = 89] = "RT", t[t.RTC = 90] = "RTC", t[t.RUBY = 91] = "RUBY", t[t.S = 92] = "S", t[t.SCRIPT = 93] = "SCRIPT", t[t.SEARCH = 94] = "SEARCH", t[t.SECTION = 95] = "SECTION", t[t.SELECT = 96] = "SELECT", t[t.SOURCE = 97] = "SOURCE", t[t.SMALL = 98] = "SMALL", t[t.SPAN = 99] = "SPAN", t[t.STRIKE = 100] = "STRIKE", t[t.STRONG = 101] = "STRONG", t[t.STYLE = 102] = "STYLE", t[t.SUB = 103] = "SUB", t[t.SUMMARY = 104] = "SUMMARY", t[t.SUP = 105] = "SUP", t[t.TABLE = 106] = "TABLE", t[t.TBODY = 107] = "TBODY", t[t.TEMPLATE = 108] = "TEMPLATE", t[t.TEXTAREA = 109] = "TEXTAREA", t[t.TFOOT = 110] = "TFOOT", t[t.TD = 111] = "TD", t[t.TH = 112] = "TH", t[t.THEAD = 113] = "THEAD", t[t.TITLE = 114] = "TITLE", t[t.TR = 115] = "TR", t[t.TRACK = 116] = "TRACK", t[t.TT = 117] = "TT", t[t.U = 118] = "U", t[t.UL = 119] = "UL", t[t.SVG = 120] = "SVG", t[t.VAR = 121] = "VAR", t[t.WBR = 122] = "WBR", t[t.XMP = 123] = "XMP";
})(B || (B = {}));
var TSn = new Map([[Be.A, B.A], [Be.ADDRESS, B.ADDRESS], [Be.ANNOTATION_XML, B.ANNOTATION_XML], [Be.APPLET, B.APPLET], [Be.AREA, B.AREA], [Be.ARTICLE, B.ARTICLE], [Be.ASIDE, B.ASIDE], [Be.B, B.B], [Be.BASE, B.BASE], [Be.BASEFONT, B.BASEFONT], [Be.BGSOUND, B.BGSOUND], [Be.BIG, B.BIG], [Be.BLOCKQUOTE, B.BLOCKQUOTE], [Be.BODY, B.BODY], [Be.BR, B.BR], [Be.BUTTON, B.BUTTON], [Be.CAPTION, B.CAPTION], [Be.CENTER, B.CENTER], [Be.CODE, B.CODE], [Be.COL, B.COL], [Be.COLGROUP, B.COLGROUP], [Be.DD, B.DD], [Be.DESC, B.DESC], [Be.DETAILS, B.DETAILS], [Be.DIALOG, B.DIALOG], [Be.DIR, B.DIR], [Be.DIV, B.DIV], [Be.DL, B.DL], [Be.DT, B.DT], [Be.EM, B.EM], [Be.EMBED, B.EMBED], [Be.FIELDSET, B.FIELDSET], [Be.FIGCAPTION, B.FIGCAPTION], [Be.FIGURE, B.FIGURE], [Be.FONT, B.FONT], [Be.FOOTER, B.FOOTER], [Be.FOREIGN_OBJECT, B.FOREIGN_OBJECT], [Be.FORM, B.FORM], [Be.FRAME, B.FRAME], [Be.FRAMESET, B.FRAMESET], [Be.H1, B.H1], [Be.H2, B.H2], [Be.H3, B.H3], [Be.H4, B.H4], [Be.H5, B.H5], [Be.H6, B.H6], [Be.HEAD, B.HEAD], [Be.HEADER, B.HEADER], [Be.HGROUP, B.HGROUP], [Be.HR, B.HR], [Be.HTML, B.HTML], [Be.I, B.I], [Be.IMG, B.IMG], [Be.IMAGE, B.IMAGE], [Be.INPUT, B.INPUT], [Be.IFRAME, B.IFRAME], [Be.KEYGEN, B.KEYGEN], [Be.LABEL, B.LABEL], [Be.LI, B.LI], [Be.LINK, B.LINK], [Be.LISTING, B.LISTING], [Be.MAIN, B.MAIN], [Be.MALIGNMARK, B.MALIGNMARK], [Be.MARQUEE, B.MARQUEE], [Be.MATH, B.MATH], [Be.MENU, B.MENU], [Be.META, B.META], [Be.MGLYPH, B.MGLYPH], [Be.MI, B.MI], [Be.MO, B.MO], [Be.MN, B.MN], [Be.MS, B.MS], [Be.MTEXT, B.MTEXT], [Be.NAV, B.NAV], [Be.NOBR, B.NOBR], [Be.NOFRAMES, B.NOFRAMES], [Be.NOEMBED, B.NOEMBED], [Be.NOSCRIPT, B.NOSCRIPT], [Be.OBJECT, B.OBJECT], [Be.OL, B.OL], [Be.OPTGROUP, B.OPTGROUP], [Be.OPTION, B.OPTION], [Be.P, B.P], [Be.PARAM, B.PARAM], [Be.PLAINTEXT, B.PLAINTEXT], [Be.PRE, B.PRE], [Be.RB, B.RB], [Be.RP, B.RP], [Be.RT, B.RT], [Be.RTC, B.RTC], [Be.RUBY, B.RUBY], [Be.S, B.S], [Be.SCRIPT, B.SCRIPT], [Be.SEARCH, B.SEARCH], [Be.SECTION, B.SECTION], [Be.SELECT, B.SELECT], [Be.SOURCE, B.SOURCE], [Be.SMALL, B.SMALL], [Be.SPAN, B.SPAN], [Be.STRIKE, B.STRIKE], [Be.STRONG, B.STRONG], [Be.STYLE, B.STYLE], [Be.SUB, B.SUB], [Be.SUMMARY, B.SUMMARY], [Be.SUP, B.SUP], [Be.TABLE, B.TABLE], [Be.TBODY, B.TBODY], [Be.TEMPLATE, B.TEMPLATE], [Be.TEXTAREA, B.TEXTAREA], [Be.TFOOT, B.TFOOT], [Be.TD, B.TD], [Be.TH, B.TH], [Be.THEAD, B.THEAD], [Be.TITLE, B.TITLE], [Be.TR, B.TR], [Be.TRACK, B.TRACK], [Be.TT, B.TT], [Be.U, B.U], [Be.UL, B.UL], [Be.SVG, B.SVG], [Be.VAR, B.VAR], [Be.WBR, B.WBR], [Be.XMP, B.XMP]]);
function f7(t) {
  var e;
  return (e = TSn.get(t)) !== null && e !== void 0 ? e : B.UNKNOWN;
}
var ut = B;
var HRe = {
  [rt.HTML]: new Set([ut.ADDRESS, ut.APPLET, ut.AREA, ut.ARTICLE, ut.ASIDE, ut.BASE, ut.BASEFONT, ut.BGSOUND, ut.BLOCKQUOTE, ut.BODY, ut.BR, ut.BUTTON, ut.CAPTION, ut.CENTER, ut.COL, ut.COLGROUP, ut.DD, ut.DETAILS, ut.DIR, ut.DIV, ut.DL, ut.DT, ut.EMBED, ut.FIELDSET, ut.FIGCAPTION, ut.FIGURE, ut.FOOTER, ut.FORM, ut.FRAME, ut.FRAMESET, ut.H1, ut.H2, ut.H3, ut.H4, ut.H5, ut.H6, ut.HEAD, ut.HEADER, ut.HGROUP, ut.HR, ut.HTML, ut.IFRAME, ut.IMG, ut.INPUT, ut.LI, ut.LINK, ut.LISTING, ut.MAIN, ut.MARQUEE, ut.MENU, ut.META, ut.NAV, ut.NOEMBED, ut.NOFRAMES, ut.NOSCRIPT, ut.OBJECT, ut.OL, ut.P, ut.PARAM, ut.PLAINTEXT, ut.PRE, ut.SCRIPT, ut.SECTION, ut.SELECT, ut.SOURCE, ut.STYLE, ut.SUMMARY, ut.TABLE, ut.TBODY, ut.TD, ut.TEMPLATE, ut.TEXTAREA, ut.TFOOT, ut.TH, ut.THEAD, ut.TITLE, ut.TR, ut.TRACK, ut.UL, ut.WBR, ut.XMP]),
  [rt.MATHML]: new Set([ut.MI, ut.MO, ut.MN, ut.MS, ut.MTEXT, ut.ANNOTATION_XML]),
  [rt.SVG]: new Set([ut.TITLE, ut.FOREIGN_OBJECT, ut.DESC]),
  [rt.XLINK]: new Set(),
  [rt.XML]: new Set(),
  [rt.XMLNS]: new Set()
};
var zS = new Set([ut.H1, ut.H2, ut.H3, ut.H4, ut.H5, ut.H6]);
var RSn = new Set([Be.STYLE, Be.SCRIPT, Be.XMP, Be.IFRAME, Be.NOEMBED, Be.NOFRAMES, Be.PLAINTEXT]);
function VRe(t, e) {
  return RSn.has(t) || e && t === Be.NOSCRIPT;
}
var me;
(function (t) {
  t[t.DATA = 0] = "DATA", t[t.RCDATA = 1] = "RCDATA", t[t.RAWTEXT = 2] = "RAWTEXT", t[t.SCRIPT_DATA = 3] = "SCRIPT_DATA", t[t.PLAINTEXT = 4] = "PLAINTEXT", t[t.TAG_OPEN = 5] = "TAG_OPEN", t[t.END_TAG_OPEN = 6] = "END_TAG_OPEN", t[t.TAG_NAME = 7] = "TAG_NAME", t[t.RCDATA_LESS_THAN_SIGN = 8] = "RCDATA_LESS_THAN_SIGN", t[t.RCDATA_END_TAG_OPEN = 9] = "RCDATA_END_TAG_OPEN", t[t.RCDATA_END_TAG_NAME = 10] = "RCDATA_END_TAG_NAME", t[t.RAWTEXT_LESS_THAN_SIGN = 11] = "RAWTEXT_LESS_THAN_SIGN", t[t.RAWTEXT_END_TAG_OPEN = 12] = "RAWTEXT_END_TAG_OPEN", t[t.RAWTEXT_END_TAG_NAME = 13] = "RAWTEXT_END_TAG_NAME", t[t.SCRIPT_DATA_LESS_THAN_SIGN = 14] = "SCRIPT_DATA_LESS_THAN_SIGN", t[t.SCRIPT_DATA_END_TAG_OPEN = 15] = "SCRIPT_DATA_END_TAG_OPEN", t[t.SCRIPT_DATA_END_TAG_NAME = 16] = "SCRIPT_DATA_END_TAG_NAME", t[t.SCRIPT_DATA_ESCAPE_START = 17] = "SCRIPT_DATA_ESCAPE_START", t[t.SCRIPT_DATA_ESCAPE_START_DASH = 18] = "SCRIPT_DATA_ESCAPE_START_DASH", t[t.SCRIPT_DATA_ESCAPED = 19] = "SCRIPT_DATA_ESCAPED", t[t.SCRIPT_DATA_ESCAPED_DASH = 20] = "SCRIPT_DATA_ESCAPED_DASH", t[t.SCRIPT_DATA_ESCAPED_DASH_DASH = 21] = "SCRIPT_DATA_ESCAPED_DASH_DASH", t[t.SCRIPT_DATA_ESCAPED_LESS_THAN_SIGN = 22] = "SCRIPT_DATA_ESCAPED_LESS_THAN_SIGN", t[t.SCRIPT_DATA_ESCAPED_END_TAG_OPEN = 23] = "SCRIPT_DATA_ESCAPED_END_TAG_OPEN", t[t.SCRIPT_DATA_ESCAPED_END_TAG_NAME = 24] = "SCRIPT_DATA_ESCAPED_END_TAG_NAME", t[t.SCRIPT_DATA_DOUBLE_ESCAPE_START = 25] = "SCRIPT_DATA_DOUBLE_ESCAPE_START", t[t.SCRIPT_DATA_DOUBLE_ESCAPED = 26] = "SCRIPT_DATA_DOUBLE_ESCAPED", t[t.SCRIPT_DATA_DOUBLE_ESCAPED_DASH = 27] = "SCRIPT_DATA_DOUBLE_ESCAPED_DASH", t[t.SCRIPT_DATA_DOUBLE_ESCAPED_DASH_DASH = 28] = "SCRIPT_DATA_DOUBLE_ESCAPED_DASH_DASH", t[t.SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN_SIGN = 29] = "SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN_SIGN", t[t.SCRIPT_DATA_DOUBLE_ESCAPE_END = 30] = "SCRIPT_DATA_DOUBLE_ESCAPE_END", t[t.BEFORE_ATTRIBUTE_NAME = 31] = "BEFORE_ATTRIBUTE_NAME", t[t.ATTRIBUTE_NAME = 32] = "ATTRIBUTE_NAME", t[t.AFTER_ATTRIBUTE_NAME = 33] = "AFTER_ATTRIBUTE_NAME", t[t.BEFORE_ATTRIBUTE_VALUE = 34] = "BEFORE_ATTRIBUTE_VALUE", t[t.ATTRIBUTE_VALUE_DOUBLE_QUOTED = 35] = "ATTRIBUTE_VALUE_DOUBLE_QUOTED", t[t.ATTRIBUTE_VALUE_SINGLE_QUOTED = 36] = "ATTRIBUTE_VALUE_SINGLE_QUOTED", t[t.ATTRIBUTE_VALUE_UNQUOTED = 37] = "ATTRIBUTE_VALUE_UNQUOTED", t[t.AFTER_ATTRIBUTE_VALUE_QUOTED = 38] = "AFTER_ATTRIBUTE_VALUE_QUOTED", t[t.SELF_CLOSING_START_TAG = 39] = "SELF_CLOSING_START_TAG", t[t.BOGUS_COMMENT = 40] = "BOGUS_COMMENT", t[t.MARKUP_DECLARATION_OPEN = 41] = "MARKUP_DECLARATION_OPEN", t[t.COMMENT_START = 42] = "COMMENT_START", t[t.COMMENT_START_DASH = 43] = "COMMENT_START_DASH", t[t.COMMENT = 44] = "COMMENT", t[t.COMMENT_LESS_THAN_SIGN = 45] = "COMMENT_LESS_THAN_SIGN", t[t.COMMENT_LESS_THAN_SIGN_BANG = 46] = "COMMENT_LESS_THAN_SIGN_BANG", t[t.COMMENT_LESS_THAN_SIGN_BANG_DASH = 47] = "COMMENT_LESS_THAN_SIGN_BANG_DASH", t[t.COMMENT_LESS_THAN_SIGN_BANG_DASH_DASH = 48] = "COMMENT_LESS_THAN_SIGN_BANG_DASH_DASH", t[t.COMMENT_END_DASH = 49] = "COMMENT_END_DASH", t[t.COMMENT_END = 50] = "COMMENT_END", t[t.COMMENT_END_BANG = 51] = "COMMENT_END_BANG", t[t.DOCTYPE = 52] = "DOCTYPE", t[t.BEFORE_DOCTYPE_NAME = 53] = "BEFORE_DOCTYPE_NAME", t[t.DOCTYPE_NAME = 54] = "DOCTYPE_NAME", t[t.AFTER_DOCTYPE_NAME = 55] = "AFTER_DOCTYPE_NAME", t[t.AFTER_DOCTYPE_PUBLIC_KEYWORD = 56] = "AFTER_DOCTYPE_PUBLIC_KEYWORD", t[t.BEFORE_DOCTYPE_PUBLIC_IDENTIFIER = 57] = "BEFORE_DOCTYPE_PUBLIC_IDENTIFIER", t[t.DOCTYPE_PUBLIC_IDENTIFIER_DOUBLE_QUOTED = 58] = "DOCTYPE_PUBLIC_IDENTIFIER_DOUBLE_QUOTED", t[t.DOCTYPE_PUBLIC_IDENTIFIER_SINGLE_QUOTED = 59] = "DOCTYPE_PUBLIC_IDENTIFIER_SINGLE_QUOTED", t[t.AFTER_DOCTYPE_PUBLIC_IDENTIFIER = 60] = "AFTER_DOCTYPE_PUBLIC_IDENTIFIER", t[t.BETWEEN_DOCTYPE_PUBLIC_AND_SYSTEM_IDENTIFIERS = 61] = "BETWEEN_DOCTYPE_PUBLIC_AND_SYSTEM_IDENTIFIERS", t[t.AFTER_DOCTYPE_SYSTEM_KEYWORD = 62] = "AFTER_DOCTYPE_SYSTEM_KEYWORD", t[t.BEFORE_DOCTYPE_SYSTEM_IDENTIFIER = 63] = "BEFORE_DOCTYPE_SYSTEM_IDENTIFIER", t[t.DOCTYPE_SYSTEM_IDENTIFIER_DOUBLE_QUOTED = 64] = "DOCTYPE_SYSTEM_IDENTIFIER_DOUBLE_QUOTED", t[t.DOCTYPE_SYSTEM_IDENTIFIER_SINGLE_QUOTED = 65] = "DOCTYPE_SYSTEM_IDENTIFIER_SINGLE_QUOTED", t[t.AFTER_DOCTYPE_SYSTEM_IDENTIFIER = 66] = "AFTER_DOCTYPE_SYSTEM_IDENTIFIER", t[t.BOGUS_DOCTYPE = 67] = "BOGUS_DOCTYPE", t[t.CDATA_SECTION = 68] = "CDATA_SECTION", t[t.CDATA_SECTION_BRACKET = 69] = "CDATA_SECTION_BRACKET", t[t.CDATA_SECTION_END = 70] = "CDATA_SECTION_END", t[t.CHARACTER_REFERENCE = 71] = "CHARACTER_REFERENCE", t[t.AMBIGUOUS_AMPERSAND = 72] = "AMBIGUOUS_AMPERSAND";
})(me || (me = {}));
var _c = {
  DATA: me.DATA,
  RCDATA: me.RCDATA,
  RAWTEXT: me.RAWTEXT,
  SCRIPT_DATA: me.SCRIPT_DATA,
  PLAINTEXT: me.PLAINTEXT,
  CDATA_SECTION: me.CDATA_SECTION
};
function NSn(t) {
  return t >= le.DIGIT_0 && t <= le.DIGIT_9;
}
function EO(t) {
  return t >= le.LATIN_CAPITAL_A && t <= le.LATIN_CAPITAL_Z;
}
function DSn(t) {
  return t >= le.LATIN_SMALL_A && t <= le.LATIN_SMALL_Z;
}
function p7(t) {
  return DSn(t) || EO(t);
}
function hDt(t) {
  return p7(t) || NSn(t);
}
function tW(t) {
  return t + 32;
}
function gDt(t) {
  return t === le.SPACE || t === le.LINE_FEED || t === le.TABULATION || t === le.FORM_FEED;
}
function mDt(t) {
  return gDt(t) || t === le.SOLIDUS || t === le.GREATER_THAN_SIGN;
}
function PSn(t) {
  return t === le.NULL ? je.nullCharacterReference : t > 1114111 ? je.characterReferenceOutsideUnicodeRange : zK(t) ? je.surrogateCharacterReference : KK(t) ? je.noncharacterCharacterReference : YK(t) || t === le.CARRIAGE_RETURN ? je.controlCharacterReference : null;
}
var vO = class {
  constructor(e, r) {
    this.options = e, this.handler = r, this.paused = !1, this.inLoop = !1, this.inForeignNode = !1, this.lastStartTagName = "", this.active = !1, this.state = me.DATA, this.returnState = me.DATA, this.entityStartPos = 0, this.consumedAfterSnapshot = -1, this.currentCharacterToken = null, this.currentToken = null, this.currentAttr = {
      name: "",
      value: ""
    }, this.preprocessor = new WK(r), this.currentLocation = this.getCurrentLocation(-1), this.entityDecoder = new ZK(XK, (n, i) => {
      this.preprocessor.pos = this.entityStartPos + i - 1, this._flushCodePointConsumedAsCharacterReference(n);
    }, r.onParseError ? {
      missingSemicolonAfterCharacterReference: () => {
        this._err(je.missingSemicolonAfterCharacterReference, 1);
      },
      absenceOfDigitsInNumericCharacterReference: n => {
        this._err(je.absenceOfDigitsInNumericCharacterReference, this.entityStartPos - this.preprocessor.pos + n);
      },
      validateNumericCharacterReference: n => {
        let i = PSn(n);
        i && this._err(i, 1);
      }
    } : void 0);
  }
  _err(e, r = 0) {
    var n, i;
    (i = (n = this.handler).onParseError) === null || i === void 0 || i.call(n, this.preprocessor.getError(e, r));
  }
  getCurrentLocation(e) {
    return this.options.sourceCodeLocationInfo ? {
      startLine: this.preprocessor.line,
      startCol: this.preprocessor.col - e,
      startOffset: this.preprocessor.offset - e,
      endLine: -1,
      endCol: -1,
      endOffset: -1
    } : null;
  }
  _runParsingLoop() {
    if (!this.inLoop) {
      for (this.inLoop = !0; this.active && !this.paused;) {
        this.consumedAfterSnapshot = 0;
        let e = this._consume();
        this._ensureHibernation() || this._callState(e);
      }
      this.inLoop = !1;
    }
  }
  pause() {
    this.paused = !0;
  }
  resume(e) {
    if (!this.paused) throw new Error("Parser was already resumed");
    this.paused = !1, !this.inLoop && (this._runParsingLoop(), this.paused || e?.());
  }
  write(e, r, n) {
    this.active = !0, this.preprocessor.write(e, r), this._runParsingLoop(), this.paused || n?.();
  }
  insertHtmlAtCurrentPos(e) {
    this.active = !0, this.preprocessor.insertHtmlAtCurrentPos(e), this._runParsingLoop();
  }
  _ensureHibernation() {
    return this.preprocessor.endOfChunkHit ? (this.preprocessor.retreat(this.consumedAfterSnapshot), this.consumedAfterSnapshot = 0, this.active = !1, !0) : !1;
  }
  _consume() {
    return this.consumedAfterSnapshot++, this.preprocessor.advance();
  }
  _advanceBy(e) {
    this.consumedAfterSnapshot += e;
    for (let r = 0; r < e; r++) this.preprocessor.advance();
  }
  _consumeSequenceIfMatch(e, r) {
    return this.preprocessor.startsWith(e, r) ? (this._advanceBy(e.length - 1), !0) : !1;
  }
  _createStartTagToken() {
    this.currentToken = {
      type: $n.START_TAG,
      tagName: "",
      tagID: B.UNKNOWN,
      selfClosing: !1,
      ackSelfClosing: !1,
      attrs: [],
      location: this.getCurrentLocation(1)
    };
  }
  _createEndTagToken() {
    this.currentToken = {
      type: $n.END_TAG,
      tagName: "",
      tagID: B.UNKNOWN,
      selfClosing: !1,
      ackSelfClosing: !1,
      attrs: [],
      location: this.getCurrentLocation(2)
    };
  }
  _createCommentToken(e) {
    this.currentToken = {
      type: $n.COMMENT,
      data: "",
      location: this.getCurrentLocation(e)
    };
  }
  _createDoctypeToken(e) {
    this.currentToken = {
      type: $n.DOCTYPE,
      name: e,
      forceQuirks: !1,
      publicId: null,
      systemId: null,
      location: this.currentLocation
    };
  }
  _createCharacterToken(e, r) {
    this.currentCharacterToken = {
      type: e,
      chars: r,
      location: this.currentLocation
    };
  }
  _createAttr(e) {
    this.currentAttr = {
      name: e,
      value: ""
    }, this.currentLocation = this.getCurrentLocation(0);
  }
  _leaveAttrName() {
    var e, r;
    let n = this.currentToken;
    if (JK(n, this.currentAttr.name) === null) {
      if (n.attrs.push(this.currentAttr), n.location && this.currentLocation) {
        let i = (e = (r = n.location).attrs) !== null && e !== void 0 ? e : r.attrs = Object.create(null);
        i[this.currentAttr.name] = this.currentLocation, this._leaveAttrValue();
      }
    } else this._err(je.duplicateAttribute);
  }
  _leaveAttrValue() {
    this.currentLocation && (this.currentLocation.endLine = this.preprocessor.line, this.currentLocation.endCol = this.preprocessor.col, this.currentLocation.endOffset = this.preprocessor.offset);
  }
  prepareToken(e) {
    this._emitCurrentCharacterToken(e.location), this.currentToken = null, e.location && (e.location.endLine = this.preprocessor.line, e.location.endCol = this.preprocessor.col + 1, e.location.endOffset = this.preprocessor.offset + 1), this.currentLocation = this.getCurrentLocation(-1);
  }
  emitCurrentTagToken() {
    let e = this.currentToken;
    this.prepareToken(e), e.tagID = f7(e.tagName), e.type === $n.START_TAG ? (this.lastStartTagName = e.tagName, this.handler.onStartTag(e)) : (e.attrs.length > 0 && this._err(je.endTagWithAttributes), e.selfClosing && this._err(je.endTagWithTrailingSolidus), this.handler.onEndTag(e)), this.preprocessor.dropParsedChunk();
  }
  emitCurrentComment(e) {
    this.prepareToken(e), this.handler.onComment(e), this.preprocessor.dropParsedChunk();
  }
  emitCurrentDoctype(e) {
    this.prepareToken(e), this.handler.onDoctype(e), this.preprocessor.dropParsedChunk();
  }
  _emitCurrentCharacterToken(e) {
    if (this.currentCharacterToken) {
      switch (e && this.currentCharacterToken.location && (this.currentCharacterToken.location.endLine = e.startLine, this.currentCharacterToken.location.endCol = e.startCol, this.currentCharacterToken.location.endOffset = e.startOffset), this.currentCharacterToken.type) {
        case $n.CHARACTER:
          {
            this.handler.onCharacter(this.currentCharacterToken);
            break;
          }
        case $n.NULL_CHARACTER:
          {
            this.handler.onNullCharacter(this.currentCharacterToken);
            break;
          }
        case $n.WHITESPACE_CHARACTER:
          {
            this.handler.onWhitespaceCharacter(this.currentCharacterToken);
            break;
          }
      }
      this.currentCharacterToken = null;
    }
  }
  _emitEOFToken() {
    let e = this.getCurrentLocation(0);
    e && (e.endLine = e.startLine, e.endCol = e.startCol, e.endOffset = e.startOffset), this._emitCurrentCharacterToken(e), this.handler.onEof({
      type: $n.EOF,
      location: e
    }), this.active = !1;
  }
  _appendCharToCurrentCharacterToken(e, r) {
    if (this.currentCharacterToken) if (this.currentCharacterToken.type === e) {
      this.currentCharacterToken.chars += r;
      return;
    } else this.currentLocation = this.getCurrentLocation(0), this._emitCurrentCharacterToken(this.currentLocation), this.preprocessor.dropParsedChunk();
    this._createCharacterToken(e, r);
  }
  _emitCodePoint(e) {
    let r = gDt(e) ? $n.WHITESPACE_CHARACTER : e === le.NULL ? $n.NULL_CHARACTER : $n.CHARACTER;
    this._appendCharToCurrentCharacterToken(r, String.fromCodePoint(e));
  }
  _emitChars(e) {
    this._appendCharToCurrentCharacterToken($n.CHARACTER, e);
  }
  _startCharacterReference() {
    this.returnState = this.state, this.state = me.CHARACTER_REFERENCE, this.entityStartPos = this.preprocessor.pos, this.entityDecoder.startEntity(this._isCharacterReferenceInAttribute() ? tm.Attribute : tm.Legacy);
  }
  _isCharacterReferenceInAttribute() {
    return this.returnState === me.ATTRIBUTE_VALUE_DOUBLE_QUOTED || this.returnState === me.ATTRIBUTE_VALUE_SINGLE_QUOTED || this.returnState === me.ATTRIBUTE_VALUE_UNQUOTED;
  }
  _flushCodePointConsumedAsCharacterReference(e) {
    this._isCharacterReferenceInAttribute() ? this.currentAttr.value += String.fromCodePoint(e) : this._emitCodePoint(e);
  }
  _callState(e) {
    switch (this.state) {
      case me.DATA:
        {
          this._stateData(e);
          break;
        }
      case me.RCDATA:
        {
          this._stateRcdata(e);
          break;
        }
      case me.RAWTEXT:
        {
          this._stateRawtext(e);
          break;
        }
      case me.SCRIPT_DATA:
        {
          this._stateScriptData(e);
          break;
        }
      case me.PLAINTEXT:
        {
          this._statePlaintext(e);
          break;
        }
      case me.TAG_OPEN:
        {
          this._stateTagOpen(e);
          break;
        }
      case me.END_TAG_OPEN:
        {
          this._stateEndTagOpen(e);
          break;
        }
      case me.TAG_NAME:
        {
          this._stateTagName(e);
          break;
        }
      case me.RCDATA_LESS_THAN_SIGN:
        {
          this._stateRcdataLessThanSign(e);
          break;
        }
      case me.RCDATA_END_TAG_OPEN:
        {
          this._stateRcdataEndTagOpen(e);
          break;
        }
      case me.RCDATA_END_TAG_NAME:
        {
          this._stateRcdataEndTagName(e);
          break;
        }
      case me.RAWTEXT_LESS_THAN_SIGN:
        {
          this._stateRawtextLessThanSign(e);
          break;
        }
      case me.RAWTEXT_END_TAG_OPEN:
        {
          this._stateRawtextEndTagOpen(e);
          break;
        }
      case me.RAWTEXT_END_TAG_NAME:
        {
          this._stateRawtextEndTagName(e);
          break;
        }
      case me.SCRIPT_DATA_LESS_THAN_SIGN:
        {
          this._stateScriptDataLessThanSign(e);
          break;
        }
      case me.SCRIPT_DATA_END_TAG_OPEN:
        {
          this._stateScriptDataEndTagOpen(e);
          break;
        }
      case me.SCRIPT_DATA_END_TAG_NAME:
        {
          this._stateScriptDataEndTagName(e);
          break;
        }
      case me.SCRIPT_DATA_ESCAPE_START:
        {
          this._stateScriptDataEscapeStart(e);
          break;
        }
      case me.SCRIPT_DATA_ESCAPE_START_DASH:
        {
          this._stateScriptDataEscapeStartDash(e);
          break;
        }
      case me.SCRIPT_DATA_ESCAPED:
        {
          this._stateScriptDataEscaped(e);
          break;
        }
      case me.SCRIPT_DATA_ESCAPED_DASH:
        {
          this._stateScriptDataEscapedDash(e);
          break;
        }
      case me.SCRIPT_DATA_ESCAPED_DASH_DASH:
        {
          this._stateScriptDataEscapedDashDash(e);
          break;
        }
      case me.SCRIPT_DATA_ESCAPED_LESS_THAN_SIGN:
        {
          this._stateScriptDataEscapedLessThanSign(e);
          break;
        }
      case me.SCRIPT_DATA_ESCAPED_END_TAG_OPEN:
        {
          this._stateScriptDataEscapedEndTagOpen(e);
          break;
        }
      case me.SCRIPT_DATA_ESCAPED_END_TAG_NAME:
        {
          this._stateScriptDataEscapedEndTagName(e);
          break;
        }
      case me.SCRIPT_DATA_DOUBLE_ESCAPE_START:
        {
          this._stateScriptDataDoubleEscapeStart(e);
          break;
        }
      case me.SCRIPT_DATA_DOUBLE_ESCAPED:
        {
          this._stateScriptDataDoubleEscaped(e);
          break;
        }
      case me.SCRIPT_DATA_DOUBLE_ESCAPED_DASH:
        {
          this._stateScriptDataDoubleEscapedDash(e);
          break;
        }
      case me.SCRIPT_DATA_DOUBLE_ESCAPED_DASH_DASH:
        {
          this._stateScriptDataDoubleEscapedDashDash(e);
          break;
        }
      case me.SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN_SIGN:
        {
          this._stateScriptDataDoubleEscapedLessThanSign(e);
          break;
        }
      case me.SCRIPT_DATA_DOUBLE_ESCAPE_END:
        {
          this._stateScriptDataDoubleEscapeEnd(e);
          break;
        }
      case me.BEFORE_ATTRIBUTE_NAME:
        {
          this._stateBeforeAttributeName(e);
          break;
        }
      case me.ATTRIBUTE_NAME:
        {
          this._stateAttributeName(e);
          break;
        }
      case me.AFTER_ATTRIBUTE_NAME:
        {
          this._stateAfterAttributeName(e);
          break;
        }
      case me.BEFORE_ATTRIBUTE_VALUE:
        {
          this._stateBeforeAttributeValue(e);
          break;
        }
      case me.ATTRIBUTE_VALUE_DOUBLE_QUOTED:
        {
          this._stateAttributeValueDoubleQuoted(e);
          break;
        }
      case me.ATTRIBUTE_VALUE_SINGLE_QUOTED:
        {
          this._stateAttributeValueSingleQuoted(e);
          break;
        }
      case me.ATTRIBUTE_VALUE_UNQUOTED:
        {
          this._stateAttributeValueUnquoted(e);
          break;
        }
      case me.AFTER_ATTRIBUTE_VALUE_QUOTED:
        {
          this._stateAfterAttributeValueQuoted(e);
          break;
        }
      case me.SELF_CLOSING_START_TAG:
        {
          this._stateSelfClosingStartTag(e);
          break;
        }
      case me.BOGUS_COMMENT:
        {
          this._stateBogusComment(e);
          break;
        }
      case me.MARKUP_DECLARATION_OPEN:
        {
          this._stateMarkupDeclarationOpen(e);
          break;
        }
      case me.COMMENT_START:
        {
          this._stateCommentStart(e);
          break;
        }
      case me.COMMENT_START_DASH:
        {
          this._stateCommentStartDash(e);
          break;
        }
      case me.COMMENT:
        {
          this._stateComment(e);
          break;
        }
      case me.COMMENT_LESS_THAN_SIGN:
        {
          this._stateCommentLessThanSign(e);
          break;
        }
      case me.COMMENT_LESS_THAN_SIGN_BANG:
        {
          this._stateCommentLessThanSignBang(e);
          break;
        }
      case me.COMMENT_LESS_THAN_SIGN_BANG_DASH:
        {
          this._stateCommentLessThanSignBangDash(e);
          break;
        }
      case me.COMMENT_LESS_THAN_SIGN_BANG_DASH_DASH:
        {
          this._stateCommentLessThanSignBangDashDash(e);
          break;
        }
      case me.COMMENT_END_DASH:
        {
          this._stateCommentEndDash(e);
          break;
        }
      case me.COMMENT_END:
        {
          this._stateCommentEnd(e);
          break;
        }
      case me.COMMENT_END_BANG:
        {
          this._stateCommentEndBang(e);
          break;
        }
      case me.DOCTYPE:
        {
          this._stateDoctype(e);
          break;
        }
      case me.BEFORE_DOCTYPE_NAME:
        {
          this._stateBeforeDoctypeName(e);
          break;
        }
      case me.DOCTYPE_NAME:
        {
          this._stateDoctypeName(e);
          break;
        }
      case me.AFTER_DOCTYPE_NAME:
        {
          this._stateAfterDoctypeName(e);
          break;
        }
      case me.AFTER_DOCTYPE_PUBLIC_KEYWORD:
        {
          this._stateAfterDoctypePublicKeyword(e);
          break;
        }
      case me.BEFORE_DOCTYPE_PUBLIC_IDENTIFIER:
        {
          this._stateBeforeDoctypePublicIdentifier(e);
          break;
        }
      case me.DOCTYPE_PUBLIC_IDENTIFIER_DOUBLE_QUOTED:
        {
          this._stateDoctypePublicIdentifierDoubleQuoted(e);
          break;
        }
      case me.DOCTYPE_PUBLIC_IDENTIFIER_SINGLE_QUOTED:
        {
          this._stateDoctypePublicIdentifierSingleQuoted(e);
          break;
        }
      case me.AFTER_DOCTYPE_PUBLIC_IDENTIFIER:
        {
          this._stateAfterDoctypePublicIdentifier(e);
          break;
        }
      case me.BETWEEN_DOCTYPE_PUBLIC_AND_SYSTEM_IDENTIFIERS:
        {
          this._stateBetweenDoctypePublicAndSystemIdentifiers(e);
          break;
        }
      case me.AFTER_DOCTYPE_SYSTEM_KEYWORD:
        {
          this._stateAfterDoctypeSystemKeyword(e);
          break;
        }
      case me.BEFORE_DOCTYPE_SYSTEM_IDENTIFIER:
        {
          this._stateBeforeDoctypeSystemIdentifier(e);
          break;
        }
      case me.DOCTYPE_SYSTEM_IDENTIFIER_DOUBLE_QUOTED:
        {
          this._stateDoctypeSystemIdentifierDoubleQuoted(e);
          break;
        }
      case me.DOCTYPE_SYSTEM_IDENTIFIER_SINGLE_QUOTED:
        {
          this._stateDoctypeSystemIdentifierSingleQuoted(e);
          break;
        }
      case me.AFTER_DOCTYPE_SYSTEM_IDENTIFIER:
        {
          this._stateAfterDoctypeSystemIdentifier(e);
          break;
        }
      case me.BOGUS_DOCTYPE:
        {
          this._stateBogusDoctype(e);
          break;
        }
      case me.CDATA_SECTION:
        {
          this._stateCdataSection(e);
          break;
        }
      case me.CDATA_SECTION_BRACKET:
        {
          this._stateCdataSectionBracket(e);
          break;
        }
      case me.CDATA_SECTION_END:
        {
          this._stateCdataSectionEnd(e);
          break;
        }
      case me.CHARACTER_REFERENCE:
        {
          this._stateCharacterReference();
          break;
        }
      case me.AMBIGUOUS_AMPERSAND:
        {
          this._stateAmbiguousAmpersand(e);
          break;
        }
      default:
        throw new Error("Unknown state");
    }
  }
  _stateData(e) {
    switch (e) {
      case le.LESS_THAN_SIGN:
        {
          this.state = me.TAG_OPEN;
          break;
        }
      case le.AMPERSAND:
        {
          this._startCharacterReference();
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this._emitCodePoint(e);
          break;
        }
      case le.EOF:
        {
          this._emitEOFToken();
          break;
        }
      default:
        this._emitCodePoint(e);
    }
  }
  _stateRcdata(e) {
    switch (e) {
      case le.AMPERSAND:
        {
          this._startCharacterReference();
          break;
        }
      case le.LESS_THAN_SIGN:
        {
          this.state = me.RCDATA_LESS_THAN_SIGN;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._emitEOFToken();
          break;
        }
      default:
        this._emitCodePoint(e);
    }
  }
  _stateRawtext(e) {
    switch (e) {
      case le.LESS_THAN_SIGN:
        {
          this.state = me.RAWTEXT_LESS_THAN_SIGN;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._emitEOFToken();
          break;
        }
      default:
        this._emitCodePoint(e);
    }
  }
  _stateScriptData(e) {
    switch (e) {
      case le.LESS_THAN_SIGN:
        {
          this.state = me.SCRIPT_DATA_LESS_THAN_SIGN;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._emitEOFToken();
          break;
        }
      default:
        this._emitCodePoint(e);
    }
  }
  _statePlaintext(e) {
    switch (e) {
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._emitEOFToken();
          break;
        }
      default:
        this._emitCodePoint(e);
    }
  }
  _stateTagOpen(e) {
    if (p7(e)) this._createStartTagToken(), this.state = me.TAG_NAME, this._stateTagName(e);else switch (e) {
      case le.EXCLAMATION_MARK:
        {
          this.state = me.MARKUP_DECLARATION_OPEN;
          break;
        }
      case le.SOLIDUS:
        {
          this.state = me.END_TAG_OPEN;
          break;
        }
      case le.QUESTION_MARK:
        {
          this._err(je.unexpectedQuestionMarkInsteadOfTagName), this._createCommentToken(1), this.state = me.BOGUS_COMMENT, this._stateBogusComment(e);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofBeforeTagName), this._emitChars("<"), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.invalidFirstCharacterOfTagName), this._emitChars("<"), this.state = me.DATA, this._stateData(e);
    }
  }
  _stateEndTagOpen(e) {
    if (p7(e)) this._createEndTagToken(), this.state = me.TAG_NAME, this._stateTagName(e);else switch (e) {
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.missingEndTagName), this.state = me.DATA;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofBeforeTagName), this._emitChars("</"), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.invalidFirstCharacterOfTagName), this._createCommentToken(2), this.state = me.BOGUS_COMMENT, this._stateBogusComment(e);
    }
  }
  _stateTagName(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        {
          this.state = me.BEFORE_ATTRIBUTE_NAME;
          break;
        }
      case le.SOLIDUS:
        {
          this.state = me.SELF_CLOSING_START_TAG;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.DATA, this.emitCurrentTagToken();
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), r.tagName += gs;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInTag), this._emitEOFToken();
          break;
        }
      default:
        r.tagName += String.fromCodePoint(EO(e) ? tW(e) : e);
    }
  }
  _stateRcdataLessThanSign(e) {
    e === le.SOLIDUS ? this.state = me.RCDATA_END_TAG_OPEN : (this._emitChars("<"), this.state = me.RCDATA, this._stateRcdata(e));
  }
  _stateRcdataEndTagOpen(e) {
    p7(e) ? (this.state = me.RCDATA_END_TAG_NAME, this._stateRcdataEndTagName(e)) : (this._emitChars("</"), this.state = me.RCDATA, this._stateRcdata(e));
  }
  handleSpecialEndTag(e) {
    if (!this.preprocessor.startsWith(this.lastStartTagName, !1)) return !this._ensureHibernation();
    this._createEndTagToken();
    let r = this.currentToken;
    switch (r.tagName = this.lastStartTagName, this.preprocessor.peek(this.lastStartTagName.length)) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        return this._advanceBy(this.lastStartTagName.length), this.state = me.BEFORE_ATTRIBUTE_NAME, !1;
      case le.SOLIDUS:
        return this._advanceBy(this.lastStartTagName.length), this.state = me.SELF_CLOSING_START_TAG, !1;
      case le.GREATER_THAN_SIGN:
        return this._advanceBy(this.lastStartTagName.length), this.emitCurrentTagToken(), this.state = me.DATA, !1;
      default:
        return !this._ensureHibernation();
    }
  }
  _stateRcdataEndTagName(e) {
    this.handleSpecialEndTag(e) && (this._emitChars("</"), this.state = me.RCDATA, this._stateRcdata(e));
  }
  _stateRawtextLessThanSign(e) {
    e === le.SOLIDUS ? this.state = me.RAWTEXT_END_TAG_OPEN : (this._emitChars("<"), this.state = me.RAWTEXT, this._stateRawtext(e));
  }
  _stateRawtextEndTagOpen(e) {
    p7(e) ? (this.state = me.RAWTEXT_END_TAG_NAME, this._stateRawtextEndTagName(e)) : (this._emitChars("</"), this.state = me.RAWTEXT, this._stateRawtext(e));
  }
  _stateRawtextEndTagName(e) {
    this.handleSpecialEndTag(e) && (this._emitChars("</"), this.state = me.RAWTEXT, this._stateRawtext(e));
  }
  _stateScriptDataLessThanSign(e) {
    switch (e) {
      case le.SOLIDUS:
        {
          this.state = me.SCRIPT_DATA_END_TAG_OPEN;
          break;
        }
      case le.EXCLAMATION_MARK:
        {
          this.state = me.SCRIPT_DATA_ESCAPE_START, this._emitChars("<!");
          break;
        }
      default:
        this._emitChars("<"), this.state = me.SCRIPT_DATA, this._stateScriptData(e);
    }
  }
  _stateScriptDataEndTagOpen(e) {
    p7(e) ? (this.state = me.SCRIPT_DATA_END_TAG_NAME, this._stateScriptDataEndTagName(e)) : (this._emitChars("</"), this.state = me.SCRIPT_DATA, this._stateScriptData(e));
  }
  _stateScriptDataEndTagName(e) {
    this.handleSpecialEndTag(e) && (this._emitChars("</"), this.state = me.SCRIPT_DATA, this._stateScriptData(e));
  }
  _stateScriptDataEscapeStart(e) {
    e === le.HYPHEN_MINUS ? (this.state = me.SCRIPT_DATA_ESCAPE_START_DASH, this._emitChars("-")) : (this.state = me.SCRIPT_DATA, this._stateScriptData(e));
  }
  _stateScriptDataEscapeStartDash(e) {
    e === le.HYPHEN_MINUS ? (this.state = me.SCRIPT_DATA_ESCAPED_DASH_DASH, this._emitChars("-")) : (this.state = me.SCRIPT_DATA, this._stateScriptData(e));
  }
  _stateScriptDataEscaped(e) {
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this.state = me.SCRIPT_DATA_ESCAPED_DASH, this._emitChars("-");
          break;
        }
      case le.LESS_THAN_SIGN:
        {
          this.state = me.SCRIPT_DATA_ESCAPED_LESS_THAN_SIGN;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInScriptHtmlCommentLikeText), this._emitEOFToken();
          break;
        }
      default:
        this._emitCodePoint(e);
    }
  }
  _stateScriptDataEscapedDash(e) {
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this.state = me.SCRIPT_DATA_ESCAPED_DASH_DASH, this._emitChars("-");
          break;
        }
      case le.LESS_THAN_SIGN:
        {
          this.state = me.SCRIPT_DATA_ESCAPED_LESS_THAN_SIGN;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this.state = me.SCRIPT_DATA_ESCAPED, this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInScriptHtmlCommentLikeText), this._emitEOFToken();
          break;
        }
      default:
        this.state = me.SCRIPT_DATA_ESCAPED, this._emitCodePoint(e);
    }
  }
  _stateScriptDataEscapedDashDash(e) {
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this._emitChars("-");
          break;
        }
      case le.LESS_THAN_SIGN:
        {
          this.state = me.SCRIPT_DATA_ESCAPED_LESS_THAN_SIGN;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.SCRIPT_DATA, this._emitChars(">");
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this.state = me.SCRIPT_DATA_ESCAPED, this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInScriptHtmlCommentLikeText), this._emitEOFToken();
          break;
        }
      default:
        this.state = me.SCRIPT_DATA_ESCAPED, this._emitCodePoint(e);
    }
  }
  _stateScriptDataEscapedLessThanSign(e) {
    e === le.SOLIDUS ? this.state = me.SCRIPT_DATA_ESCAPED_END_TAG_OPEN : p7(e) ? (this._emitChars("<"), this.state = me.SCRIPT_DATA_DOUBLE_ESCAPE_START, this._stateScriptDataDoubleEscapeStart(e)) : (this._emitChars("<"), this.state = me.SCRIPT_DATA_ESCAPED, this._stateScriptDataEscaped(e));
  }
  _stateScriptDataEscapedEndTagOpen(e) {
    p7(e) ? (this.state = me.SCRIPT_DATA_ESCAPED_END_TAG_NAME, this._stateScriptDataEscapedEndTagName(e)) : (this._emitChars("</"), this.state = me.SCRIPT_DATA_ESCAPED, this._stateScriptDataEscaped(e));
  }
  _stateScriptDataEscapedEndTagName(e) {
    this.handleSpecialEndTag(e) && (this._emitChars("</"), this.state = me.SCRIPT_DATA_ESCAPED, this._stateScriptDataEscaped(e));
  }
  _stateScriptDataDoubleEscapeStart(e) {
    if (this.preprocessor.startsWith(au.SCRIPT, !1) && mDt(this.preprocessor.peek(au.SCRIPT.length))) {
      this._emitCodePoint(e);
      for (let r = 0; r < au.SCRIPT.length; r++) this._emitCodePoint(this._consume());
      this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED;
    } else this._ensureHibernation() || (this.state = me.SCRIPT_DATA_ESCAPED, this._stateScriptDataEscaped(e));
  }
  _stateScriptDataDoubleEscaped(e) {
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED_DASH, this._emitChars("-");
          break;
        }
      case le.LESS_THAN_SIGN:
        {
          this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN_SIGN, this._emitChars("<");
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInScriptHtmlCommentLikeText), this._emitEOFToken();
          break;
        }
      default:
        this._emitCodePoint(e);
    }
  }
  _stateScriptDataDoubleEscapedDash(e) {
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED_DASH_DASH, this._emitChars("-");
          break;
        }
      case le.LESS_THAN_SIGN:
        {
          this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN_SIGN, this._emitChars("<");
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED, this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInScriptHtmlCommentLikeText), this._emitEOFToken();
          break;
        }
      default:
        this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED, this._emitCodePoint(e);
    }
  }
  _stateScriptDataDoubleEscapedDashDash(e) {
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this._emitChars("-");
          break;
        }
      case le.LESS_THAN_SIGN:
        {
          this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED_LESS_THAN_SIGN, this._emitChars("<");
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.SCRIPT_DATA, this._emitChars(">");
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED, this._emitChars(gs);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInScriptHtmlCommentLikeText), this._emitEOFToken();
          break;
        }
      default:
        this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED, this._emitCodePoint(e);
    }
  }
  _stateScriptDataDoubleEscapedLessThanSign(e) {
    e === le.SOLIDUS ? (this.state = me.SCRIPT_DATA_DOUBLE_ESCAPE_END, this._emitChars("/")) : (this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED, this._stateScriptDataDoubleEscaped(e));
  }
  _stateScriptDataDoubleEscapeEnd(e) {
    if (this.preprocessor.startsWith(au.SCRIPT, !1) && mDt(this.preprocessor.peek(au.SCRIPT.length))) {
      this._emitCodePoint(e);
      for (let r = 0; r < au.SCRIPT.length; r++) this._emitCodePoint(this._consume());
      this.state = me.SCRIPT_DATA_ESCAPED;
    } else this._ensureHibernation() || (this.state = me.SCRIPT_DATA_DOUBLE_ESCAPED, this._stateScriptDataDoubleEscaped(e));
  }
  _stateBeforeAttributeName(e) {
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        break;
      case le.SOLIDUS:
      case le.GREATER_THAN_SIGN:
      case le.EOF:
        {
          this.state = me.AFTER_ATTRIBUTE_NAME, this._stateAfterAttributeName(e);
          break;
        }
      case le.EQUALS_SIGN:
        {
          this._err(je.unexpectedEqualsSignBeforeAttributeName), this._createAttr("="), this.state = me.ATTRIBUTE_NAME;
          break;
        }
      default:
        this._createAttr(""), this.state = me.ATTRIBUTE_NAME, this._stateAttributeName(e);
    }
  }
  _stateAttributeName(e) {
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
      case le.SOLIDUS:
      case le.GREATER_THAN_SIGN:
      case le.EOF:
        {
          this._leaveAttrName(), this.state = me.AFTER_ATTRIBUTE_NAME, this._stateAfterAttributeName(e);
          break;
        }
      case le.EQUALS_SIGN:
        {
          this._leaveAttrName(), this.state = me.BEFORE_ATTRIBUTE_VALUE;
          break;
        }
      case le.QUOTATION_MARK:
      case le.APOSTROPHE:
      case le.LESS_THAN_SIGN:
        {
          this._err(je.unexpectedCharacterInAttributeName), this.currentAttr.name += String.fromCodePoint(e);
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this.currentAttr.name += gs;
          break;
        }
      default:
        this.currentAttr.name += String.fromCodePoint(EO(e) ? tW(e) : e);
    }
  }
  _stateAfterAttributeName(e) {
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        break;
      case le.SOLIDUS:
        {
          this.state = me.SELF_CLOSING_START_TAG;
          break;
        }
      case le.EQUALS_SIGN:
        {
          this.state = me.BEFORE_ATTRIBUTE_VALUE;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.DATA, this.emitCurrentTagToken();
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInTag), this._emitEOFToken();
          break;
        }
      default:
        this._createAttr(""), this.state = me.ATTRIBUTE_NAME, this._stateAttributeName(e);
    }
  }
  _stateBeforeAttributeValue(e) {
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        break;
      case le.QUOTATION_MARK:
        {
          this.state = me.ATTRIBUTE_VALUE_DOUBLE_QUOTED;
          break;
        }
      case le.APOSTROPHE:
        {
          this.state = me.ATTRIBUTE_VALUE_SINGLE_QUOTED;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.missingAttributeValue), this.state = me.DATA, this.emitCurrentTagToken();
          break;
        }
      default:
        this.state = me.ATTRIBUTE_VALUE_UNQUOTED, this._stateAttributeValueUnquoted(e);
    }
  }
  _stateAttributeValueDoubleQuoted(e) {
    switch (e) {
      case le.QUOTATION_MARK:
        {
          this.state = me.AFTER_ATTRIBUTE_VALUE_QUOTED;
          break;
        }
      case le.AMPERSAND:
        {
          this._startCharacterReference();
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this.currentAttr.value += gs;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInTag), this._emitEOFToken();
          break;
        }
      default:
        this.currentAttr.value += String.fromCodePoint(e);
    }
  }
  _stateAttributeValueSingleQuoted(e) {
    switch (e) {
      case le.APOSTROPHE:
        {
          this.state = me.AFTER_ATTRIBUTE_VALUE_QUOTED;
          break;
        }
      case le.AMPERSAND:
        {
          this._startCharacterReference();
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this.currentAttr.value += gs;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInTag), this._emitEOFToken();
          break;
        }
      default:
        this.currentAttr.value += String.fromCodePoint(e);
    }
  }
  _stateAttributeValueUnquoted(e) {
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        {
          this._leaveAttrValue(), this.state = me.BEFORE_ATTRIBUTE_NAME;
          break;
        }
      case le.AMPERSAND:
        {
          this._startCharacterReference();
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._leaveAttrValue(), this.state = me.DATA, this.emitCurrentTagToken();
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this.currentAttr.value += gs;
          break;
        }
      case le.QUOTATION_MARK:
      case le.APOSTROPHE:
      case le.LESS_THAN_SIGN:
      case le.EQUALS_SIGN:
      case le.GRAVE_ACCENT:
        {
          this._err(je.unexpectedCharacterInUnquotedAttributeValue), this.currentAttr.value += String.fromCodePoint(e);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInTag), this._emitEOFToken();
          break;
        }
      default:
        this.currentAttr.value += String.fromCodePoint(e);
    }
  }
  _stateAfterAttributeValueQuoted(e) {
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        {
          this._leaveAttrValue(), this.state = me.BEFORE_ATTRIBUTE_NAME;
          break;
        }
      case le.SOLIDUS:
        {
          this._leaveAttrValue(), this.state = me.SELF_CLOSING_START_TAG;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._leaveAttrValue(), this.state = me.DATA, this.emitCurrentTagToken();
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInTag), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.missingWhitespaceBetweenAttributes), this.state = me.BEFORE_ATTRIBUTE_NAME, this._stateBeforeAttributeName(e);
    }
  }
  _stateSelfClosingStartTag(e) {
    switch (e) {
      case le.GREATER_THAN_SIGN:
        {
          let r = this.currentToken;
          r.selfClosing = !0, this.state = me.DATA, this.emitCurrentTagToken();
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInTag), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.unexpectedSolidusInTag), this.state = me.BEFORE_ATTRIBUTE_NAME, this._stateBeforeAttributeName(e);
    }
  }
  _stateBogusComment(e) {
    let r = this.currentToken;
    switch (e) {
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.DATA, this.emitCurrentComment(r);
          break;
        }
      case le.EOF:
        {
          this.emitCurrentComment(r), this._emitEOFToken();
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), r.data += gs;
          break;
        }
      default:
        r.data += String.fromCodePoint(e);
    }
  }
  _stateMarkupDeclarationOpen(e) {
    this._consumeSequenceIfMatch(au.DASH_DASH, !0) ? (this._createCommentToken(au.DASH_DASH.length + 1), this.state = me.COMMENT_START) : this._consumeSequenceIfMatch(au.DOCTYPE, !1) ? (this.currentLocation = this.getCurrentLocation(au.DOCTYPE.length + 1), this.state = me.DOCTYPE) : this._consumeSequenceIfMatch(au.CDATA_START, !0) ? this.inForeignNode ? this.state = me.CDATA_SECTION : (this._err(je.cdataInHtmlContent), this._createCommentToken(au.CDATA_START.length + 1), this.currentToken.data = "[CDATA[", this.state = me.BOGUS_COMMENT) : this._ensureHibernation() || (this._err(je.incorrectlyOpenedComment), this._createCommentToken(2), this.state = me.BOGUS_COMMENT, this._stateBogusComment(e));
  }
  _stateCommentStart(e) {
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this.state = me.COMMENT_START_DASH;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.abruptClosingOfEmptyComment), this.state = me.DATA;
          let r = this.currentToken;
          this.emitCurrentComment(r);
          break;
        }
      default:
        this.state = me.COMMENT, this._stateComment(e);
    }
  }
  _stateCommentStartDash(e) {
    let r = this.currentToken;
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this.state = me.COMMENT_END;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.abruptClosingOfEmptyComment), this.state = me.DATA, this.emitCurrentComment(r);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInComment), this.emitCurrentComment(r), this._emitEOFToken();
          break;
        }
      default:
        r.data += "-", this.state = me.COMMENT, this._stateComment(e);
    }
  }
  _stateComment(e) {
    let r = this.currentToken;
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this.state = me.COMMENT_END_DASH;
          break;
        }
      case le.LESS_THAN_SIGN:
        {
          r.data += "<", this.state = me.COMMENT_LESS_THAN_SIGN;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), r.data += gs;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInComment), this.emitCurrentComment(r), this._emitEOFToken();
          break;
        }
      default:
        r.data += String.fromCodePoint(e);
    }
  }
  _stateCommentLessThanSign(e) {
    let r = this.currentToken;
    switch (e) {
      case le.EXCLAMATION_MARK:
        {
          r.data += "!", this.state = me.COMMENT_LESS_THAN_SIGN_BANG;
          break;
        }
      case le.LESS_THAN_SIGN:
        {
          r.data += "<";
          break;
        }
      default:
        this.state = me.COMMENT, this._stateComment(e);
    }
  }
  _stateCommentLessThanSignBang(e) {
    e === le.HYPHEN_MINUS ? this.state = me.COMMENT_LESS_THAN_SIGN_BANG_DASH : (this.state = me.COMMENT, this._stateComment(e));
  }
  _stateCommentLessThanSignBangDash(e) {
    e === le.HYPHEN_MINUS ? this.state = me.COMMENT_LESS_THAN_SIGN_BANG_DASH_DASH : (this.state = me.COMMENT_END_DASH, this._stateCommentEndDash(e));
  }
  _stateCommentLessThanSignBangDashDash(e) {
    e !== le.GREATER_THAN_SIGN && e !== le.EOF && this._err(je.nestedComment), this.state = me.COMMENT_END, this._stateCommentEnd(e);
  }
  _stateCommentEndDash(e) {
    let r = this.currentToken;
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          this.state = me.COMMENT_END;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInComment), this.emitCurrentComment(r), this._emitEOFToken();
          break;
        }
      default:
        r.data += "-", this.state = me.COMMENT, this._stateComment(e);
    }
  }
  _stateCommentEnd(e) {
    let r = this.currentToken;
    switch (e) {
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.DATA, this.emitCurrentComment(r);
          break;
        }
      case le.EXCLAMATION_MARK:
        {
          this.state = me.COMMENT_END_BANG;
          break;
        }
      case le.HYPHEN_MINUS:
        {
          r.data += "-";
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInComment), this.emitCurrentComment(r), this._emitEOFToken();
          break;
        }
      default:
        r.data += "--", this.state = me.COMMENT, this._stateComment(e);
    }
  }
  _stateCommentEndBang(e) {
    let r = this.currentToken;
    switch (e) {
      case le.HYPHEN_MINUS:
        {
          r.data += "--!", this.state = me.COMMENT_END_DASH;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.incorrectlyClosedComment), this.state = me.DATA, this.emitCurrentComment(r);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInComment), this.emitCurrentComment(r), this._emitEOFToken();
          break;
        }
      default:
        r.data += "--!", this.state = me.COMMENT, this._stateComment(e);
    }
  }
  _stateDoctype(e) {
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        {
          this.state = me.BEFORE_DOCTYPE_NAME;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.BEFORE_DOCTYPE_NAME, this._stateBeforeDoctypeName(e);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), this._createDoctypeToken(null);
          let r = this.currentToken;
          r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.missingWhitespaceBeforeDoctypeName), this.state = me.BEFORE_DOCTYPE_NAME, this._stateBeforeDoctypeName(e);
    }
  }
  _stateBeforeDoctypeName(e) {
    if (EO(e)) this._createDoctypeToken(String.fromCharCode(tW(e))), this.state = me.DOCTYPE_NAME;else switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        break;
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), this._createDoctypeToken(gs), this.state = me.DOCTYPE_NAME;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.missingDoctypeName), this._createDoctypeToken(null);
          let r = this.currentToken;
          r.forceQuirks = !0, this.emitCurrentDoctype(r), this.state = me.DATA;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), this._createDoctypeToken(null);
          let r = this.currentToken;
          r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._createDoctypeToken(String.fromCodePoint(e)), this.state = me.DOCTYPE_NAME;
    }
  }
  _stateDoctypeName(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        {
          this.state = me.AFTER_DOCTYPE_NAME;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.DATA, this.emitCurrentDoctype(r);
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), r.name += gs;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        r.name += String.fromCodePoint(EO(e) ? tW(e) : e);
    }
  }
  _stateAfterDoctypeName(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        break;
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.DATA, this.emitCurrentDoctype(r);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._consumeSequenceIfMatch(au.PUBLIC, !1) ? this.state = me.AFTER_DOCTYPE_PUBLIC_KEYWORD : this._consumeSequenceIfMatch(au.SYSTEM, !1) ? this.state = me.AFTER_DOCTYPE_SYSTEM_KEYWORD : this._ensureHibernation() || (this._err(je.invalidCharacterSequenceAfterDoctypeName), r.forceQuirks = !0, this.state = me.BOGUS_DOCTYPE, this._stateBogusDoctype(e));
    }
  }
  _stateAfterDoctypePublicKeyword(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        {
          this.state = me.BEFORE_DOCTYPE_PUBLIC_IDENTIFIER;
          break;
        }
      case le.QUOTATION_MARK:
        {
          this._err(je.missingWhitespaceAfterDoctypePublicKeyword), r.publicId = "", this.state = me.DOCTYPE_PUBLIC_IDENTIFIER_DOUBLE_QUOTED;
          break;
        }
      case le.APOSTROPHE:
        {
          this._err(je.missingWhitespaceAfterDoctypePublicKeyword), r.publicId = "", this.state = me.DOCTYPE_PUBLIC_IDENTIFIER_SINGLE_QUOTED;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.missingDoctypePublicIdentifier), r.forceQuirks = !0, this.state = me.DATA, this.emitCurrentDoctype(r);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.missingQuoteBeforeDoctypePublicIdentifier), r.forceQuirks = !0, this.state = me.BOGUS_DOCTYPE, this._stateBogusDoctype(e);
    }
  }
  _stateBeforeDoctypePublicIdentifier(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        break;
      case le.QUOTATION_MARK:
        {
          r.publicId = "", this.state = me.DOCTYPE_PUBLIC_IDENTIFIER_DOUBLE_QUOTED;
          break;
        }
      case le.APOSTROPHE:
        {
          r.publicId = "", this.state = me.DOCTYPE_PUBLIC_IDENTIFIER_SINGLE_QUOTED;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.missingDoctypePublicIdentifier), r.forceQuirks = !0, this.state = me.DATA, this.emitCurrentDoctype(r);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.missingQuoteBeforeDoctypePublicIdentifier), r.forceQuirks = !0, this.state = me.BOGUS_DOCTYPE, this._stateBogusDoctype(e);
    }
  }
  _stateDoctypePublicIdentifierDoubleQuoted(e) {
    let r = this.currentToken;
    switch (e) {
      case le.QUOTATION_MARK:
        {
          this.state = me.AFTER_DOCTYPE_PUBLIC_IDENTIFIER;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), r.publicId += gs;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.abruptDoctypePublicIdentifier), r.forceQuirks = !0, this.emitCurrentDoctype(r), this.state = me.DATA;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        r.publicId += String.fromCodePoint(e);
    }
  }
  _stateDoctypePublicIdentifierSingleQuoted(e) {
    let r = this.currentToken;
    switch (e) {
      case le.APOSTROPHE:
        {
          this.state = me.AFTER_DOCTYPE_PUBLIC_IDENTIFIER;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), r.publicId += gs;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.abruptDoctypePublicIdentifier), r.forceQuirks = !0, this.emitCurrentDoctype(r), this.state = me.DATA;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        r.publicId += String.fromCodePoint(e);
    }
  }
  _stateAfterDoctypePublicIdentifier(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        {
          this.state = me.BETWEEN_DOCTYPE_PUBLIC_AND_SYSTEM_IDENTIFIERS;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.DATA, this.emitCurrentDoctype(r);
          break;
        }
      case le.QUOTATION_MARK:
        {
          this._err(je.missingWhitespaceBetweenDoctypePublicAndSystemIdentifiers), r.systemId = "", this.state = me.DOCTYPE_SYSTEM_IDENTIFIER_DOUBLE_QUOTED;
          break;
        }
      case le.APOSTROPHE:
        {
          this._err(je.missingWhitespaceBetweenDoctypePublicAndSystemIdentifiers), r.systemId = "", this.state = me.DOCTYPE_SYSTEM_IDENTIFIER_SINGLE_QUOTED;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.missingQuoteBeforeDoctypeSystemIdentifier), r.forceQuirks = !0, this.state = me.BOGUS_DOCTYPE, this._stateBogusDoctype(e);
    }
  }
  _stateBetweenDoctypePublicAndSystemIdentifiers(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        break;
      case le.GREATER_THAN_SIGN:
        {
          this.emitCurrentDoctype(r), this.state = me.DATA;
          break;
        }
      case le.QUOTATION_MARK:
        {
          r.systemId = "", this.state = me.DOCTYPE_SYSTEM_IDENTIFIER_DOUBLE_QUOTED;
          break;
        }
      case le.APOSTROPHE:
        {
          r.systemId = "", this.state = me.DOCTYPE_SYSTEM_IDENTIFIER_SINGLE_QUOTED;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.missingQuoteBeforeDoctypeSystemIdentifier), r.forceQuirks = !0, this.state = me.BOGUS_DOCTYPE, this._stateBogusDoctype(e);
    }
  }
  _stateAfterDoctypeSystemKeyword(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        {
          this.state = me.BEFORE_DOCTYPE_SYSTEM_IDENTIFIER;
          break;
        }
      case le.QUOTATION_MARK:
        {
          this._err(je.missingWhitespaceAfterDoctypeSystemKeyword), r.systemId = "", this.state = me.DOCTYPE_SYSTEM_IDENTIFIER_DOUBLE_QUOTED;
          break;
        }
      case le.APOSTROPHE:
        {
          this._err(je.missingWhitespaceAfterDoctypeSystemKeyword), r.systemId = "", this.state = me.DOCTYPE_SYSTEM_IDENTIFIER_SINGLE_QUOTED;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.missingDoctypeSystemIdentifier), r.forceQuirks = !0, this.state = me.DATA, this.emitCurrentDoctype(r);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.missingQuoteBeforeDoctypeSystemIdentifier), r.forceQuirks = !0, this.state = me.BOGUS_DOCTYPE, this._stateBogusDoctype(e);
    }
  }
  _stateBeforeDoctypeSystemIdentifier(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        break;
      case le.QUOTATION_MARK:
        {
          r.systemId = "", this.state = me.DOCTYPE_SYSTEM_IDENTIFIER_DOUBLE_QUOTED;
          break;
        }
      case le.APOSTROPHE:
        {
          r.systemId = "", this.state = me.DOCTYPE_SYSTEM_IDENTIFIER_SINGLE_QUOTED;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.missingDoctypeSystemIdentifier), r.forceQuirks = !0, this.state = me.DATA, this.emitCurrentDoctype(r);
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.missingQuoteBeforeDoctypeSystemIdentifier), r.forceQuirks = !0, this.state = me.BOGUS_DOCTYPE, this._stateBogusDoctype(e);
    }
  }
  _stateDoctypeSystemIdentifierDoubleQuoted(e) {
    let r = this.currentToken;
    switch (e) {
      case le.QUOTATION_MARK:
        {
          this.state = me.AFTER_DOCTYPE_SYSTEM_IDENTIFIER;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), r.systemId += gs;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.abruptDoctypeSystemIdentifier), r.forceQuirks = !0, this.emitCurrentDoctype(r), this.state = me.DATA;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        r.systemId += String.fromCodePoint(e);
    }
  }
  _stateDoctypeSystemIdentifierSingleQuoted(e) {
    let r = this.currentToken;
    switch (e) {
      case le.APOSTROPHE:
        {
          this.state = me.AFTER_DOCTYPE_SYSTEM_IDENTIFIER;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter), r.systemId += gs;
          break;
        }
      case le.GREATER_THAN_SIGN:
        {
          this._err(je.abruptDoctypeSystemIdentifier), r.forceQuirks = !0, this.emitCurrentDoctype(r), this.state = me.DATA;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        r.systemId += String.fromCodePoint(e);
    }
  }
  _stateAfterDoctypeSystemIdentifier(e) {
    let r = this.currentToken;
    switch (e) {
      case le.SPACE:
      case le.LINE_FEED:
      case le.TABULATION:
      case le.FORM_FEED:
        break;
      case le.GREATER_THAN_SIGN:
        {
          this.emitCurrentDoctype(r), this.state = me.DATA;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInDoctype), r.forceQuirks = !0, this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
        this._err(je.unexpectedCharacterAfterDoctypeSystemIdentifier), this.state = me.BOGUS_DOCTYPE, this._stateBogusDoctype(e);
    }
  }
  _stateBogusDoctype(e) {
    let r = this.currentToken;
    switch (e) {
      case le.GREATER_THAN_SIGN:
        {
          this.emitCurrentDoctype(r), this.state = me.DATA;
          break;
        }
      case le.NULL:
        {
          this._err(je.unexpectedNullCharacter);
          break;
        }
      case le.EOF:
        {
          this.emitCurrentDoctype(r), this._emitEOFToken();
          break;
        }
      default:
    }
  }
  _stateCdataSection(e) {
    switch (e) {
      case le.RIGHT_SQUARE_BRACKET:
        {
          this.state = me.CDATA_SECTION_BRACKET;
          break;
        }
      case le.EOF:
        {
          this._err(je.eofInCdata), this._emitEOFToken();
          break;
        }
      default:
        this._emitCodePoint(e);
    }
  }
  _stateCdataSectionBracket(e) {
    e === le.RIGHT_SQUARE_BRACKET ? this.state = me.CDATA_SECTION_END : (this._emitChars("]"), this.state = me.CDATA_SECTION, this._stateCdataSection(e));
  }
  _stateCdataSectionEnd(e) {
    switch (e) {
      case le.GREATER_THAN_SIGN:
        {
          this.state = me.DATA;
          break;
        }
      case le.RIGHT_SQUARE_BRACKET:
        {
          this._emitChars("]");
          break;
        }
      default:
        this._emitChars("]]"), this.state = me.CDATA_SECTION, this._stateCdataSection(e);
    }
  }
  _stateCharacterReference() {
    let e = this.entityDecoder.write(this.preprocessor.html, this.preprocessor.pos);
    if (e < 0) if (this.preprocessor.lastChunkWritten) e = this.entityDecoder.end();else {
      this.active = !1, this.preprocessor.pos = this.preprocessor.html.length - 1, this.consumedAfterSnapshot = 0, this.preprocessor.endOfChunkHit = !0;
      return;
    }
    e === 0 ? (this.preprocessor.pos = this.entityStartPos, this._flushCodePointConsumedAsCharacterReference(le.AMPERSAND), this.state = !this._isCharacterReferenceInAttribute() && hDt(this.preprocessor.peek(1)) ? me.AMBIGUOUS_AMPERSAND : this.returnState) : this.state = this.returnState;
  }
  _stateAmbiguousAmpersand(e) {
    hDt(e) ? this._flushCodePointConsumedAsCharacterReference(e) : (e === le.SEMICOLON && this._err(je.unknownNamedCharacterReference), this.state = this.returnState, this._callState(e));
  }
};
var _Dt = new Set([B.DD, B.DT, B.LI, B.OPTGROUP, B.OPTION, B.P, B.RB, B.RP, B.RT, B.RTC]);
var yDt = new Set([..._Dt, B.CAPTION, B.COLGROUP, B.TBODY, B.TD, B.TFOOT, B.TH, B.THEAD, B.TR]);
var rW = new Set([B.APPLET, B.CAPTION, B.HTML, B.MARQUEE, B.OBJECT, B.TABLE, B.TD, B.TEMPLATE, B.TH]);
var OSn = new Set([...rW, B.OL, B.UL]);
var kSn = new Set([...rW, B.BUTTON]);
var bDt = new Set([B.ANNOTATION_XML, B.MI, B.MN, B.MO, B.MS, B.MTEXT]);
var ADt = new Set([B.DESC, B.FOREIGN_OBJECT, B.TITLE]);
var BSn = new Set([B.TR, B.TEMPLATE, B.HTML]);
var MSn = new Set([B.TBODY, B.TFOOT, B.THEAD, B.TEMPLATE, B.HTML]);
var LSn = new Set([B.TABLE, B.TEMPLATE, B.HTML]);
var USn = new Set([B.TD, B.TH]);
var nW = class {
  get currentTmplContentOrNode() {
    return this._isInTemplate() ? this.treeAdapter.getTemplateContent(this.current) : this.current;
  }
  constructor(e, r, n) {
    this.treeAdapter = r, this.handler = n, this.items = [], this.tagIDs = [], this.stackTop = -1, this.tmplCount = 0, this.currentTagId = B.UNKNOWN, this.current = e;
  }
  _indexOf(e) {
    return this.items.lastIndexOf(e, this.stackTop);
  }
  _isInTemplate() {
    return this.currentTagId === B.TEMPLATE && this.treeAdapter.getNamespaceURI(this.current) === rt.HTML;
  }
  _updateCurrentElement() {
    this.current = this.items[this.stackTop], this.currentTagId = this.tagIDs[this.stackTop];
  }
  push(e, r) {
    this.stackTop++, this.items[this.stackTop] = e, this.current = e, this.tagIDs[this.stackTop] = r, this.currentTagId = r, this._isInTemplate() && this.tmplCount++, this.handler.onItemPush(e, r, !0);
  }
  pop() {
    let e = this.current;
    this.tmplCount > 0 && this._isInTemplate() && this.tmplCount--, this.stackTop--, this._updateCurrentElement(), this.handler.onItemPop(e, !0);
  }
  replace(e, r) {
    let n = this._indexOf(e);
    this.items[n] = r, n === this.stackTop && (this.current = r);
  }
  insertAfter(e, r, n) {
    let i = this._indexOf(e) + 1;
    this.items.splice(i, 0, r), this.tagIDs.splice(i, 0, n), this.stackTop++, i === this.stackTop && this._updateCurrentElement(), this.current && this.currentTagId !== void 0 && this.handler.onItemPush(this.current, this.currentTagId, i === this.stackTop);
  }
  popUntilTagNamePopped(e) {
    let r = this.stackTop + 1;
    do r = this.tagIDs.lastIndexOf(e, r - 1); while (r > 0 && this.treeAdapter.getNamespaceURI(this.items[r]) !== rt.HTML);
    this.shortenToLength(Math.max(r, 0));
  }
  shortenToLength(e) {
    for (; this.stackTop >= e;) {
      let r = this.current;
      this.tmplCount > 0 && this._isInTemplate() && (this.tmplCount -= 1), this.stackTop--, this._updateCurrentElement(), this.handler.onItemPop(r, this.stackTop < e);
    }
  }
  popUntilElementPopped(e) {
    let r = this._indexOf(e);
    this.shortenToLength(Math.max(r, 0));
  }
  popUntilPopped(e, r) {
    let n = this._indexOfTagNames(e, r);
    this.shortenToLength(Math.max(n, 0));
  }
  popUntilNumberedHeaderPopped() {
    this.popUntilPopped(zS, rt.HTML);
  }
  popUntilTableCellPopped() {
    this.popUntilPopped(USn, rt.HTML);
  }
  popAllUpToHtmlElement() {
    this.tmplCount = 0, this.shortenToLength(1);
  }
  _indexOfTagNames(e, r) {
    for (let n = this.stackTop; n >= 0; n--) if (e.has(this.tagIDs[n]) && this.treeAdapter.getNamespaceURI(this.items[n]) === r) return n;
    return -1;
  }
  clearBackTo(e, r) {
    let n = this._indexOfTagNames(e, r);
    this.shortenToLength(n + 1);
  }
  clearBackToTableContext() {
    this.clearBackTo(LSn, rt.HTML);
  }
  clearBackToTableBodyContext() {
    this.clearBackTo(MSn, rt.HTML);
  }
  clearBackToTableRowContext() {
    this.clearBackTo(BSn, rt.HTML);
  }
  remove(e) {
    let r = this._indexOf(e);
    r >= 0 && (r === this.stackTop ? this.pop() : (this.items.splice(r, 1), this.tagIDs.splice(r, 1), this.stackTop--, this._updateCurrentElement(), this.handler.onItemPop(e, !1)));
  }
  tryPeekProperlyNestedBodyElement() {
    return this.stackTop >= 1 && this.tagIDs[1] === B.BODY ? this.items[1] : null;
  }
  contains(e) {
    return this._indexOf(e) > -1;
  }
  getCommonAncestor(e) {
    let r = this._indexOf(e) - 1;
    return r >= 0 ? this.items[r] : null;
  }
  isRootHtmlElementCurrent() {
    return this.stackTop === 0 && this.tagIDs[0] === B.HTML;
  }
  hasInDynamicScope(e, r) {
    for (let n = this.stackTop; n >= 0; n--) {
      let i = this.tagIDs[n];
      switch (this.treeAdapter.getNamespaceURI(this.items[n])) {
        case rt.HTML:
          {
            if (i === e) return !0;
            if (r.has(i)) return !1;
            break;
          }
        case rt.SVG:
          {
            if (ADt.has(i)) return !1;
            break;
          }
        case rt.MATHML:
          {
            if (bDt.has(i)) return !1;
            break;
          }
      }
    }
    return !0;
  }
  hasInScope(e) {
    return this.hasInDynamicScope(e, rW);
  }
  hasInListItemScope(e) {
    return this.hasInDynamicScope(e, OSn);
  }
  hasInButtonScope(e) {
    return this.hasInDynamicScope(e, kSn);
  }
  hasNumberedHeaderInScope() {
    for (let e = this.stackTop; e >= 0; e--) {
      let r = this.tagIDs[e];
      switch (this.treeAdapter.getNamespaceURI(this.items[e])) {
        case rt.HTML:
          {
            if (zS.has(r)) return !0;
            if (rW.has(r)) return !1;
            break;
          }
        case rt.SVG:
          {
            if (ADt.has(r)) return !1;
            break;
          }
        case rt.MATHML:
          {
            if (bDt.has(r)) return !1;
            break;
          }
      }
    }
    return !0;
  }
  hasInTableScope(e) {
    for (let r = this.stackTop; r >= 0; r--) if (this.treeAdapter.getNamespaceURI(this.items[r]) === rt.HTML) switch (this.tagIDs[r]) {
      case e:
        return !0;
      case B.TABLE:
      case B.HTML:
        return !1;
    }
    return !0;
  }
  hasTableBodyContextInTableScope() {
    for (let e = this.stackTop; e >= 0; e--) if (this.treeAdapter.getNamespaceURI(this.items[e]) === rt.HTML) switch (this.tagIDs[e]) {
      case B.TBODY:
      case B.THEAD:
      case B.TFOOT:
        return !0;
      case B.TABLE:
      case B.HTML:
        return !1;
    }
    return !0;
  }
  hasInSelectScope(e) {
    for (let r = this.stackTop; r >= 0; r--) if (this.treeAdapter.getNamespaceURI(this.items[r]) === rt.HTML) switch (this.tagIDs[r]) {
      case e:
        return !0;
      case B.OPTION:
      case B.OPTGROUP:
        break;
      default:
        return !1;
    }
    return !0;
  }
  generateImpliedEndTags() {
    for (; this.currentTagId !== void 0 && _Dt.has(this.currentTagId);) this.pop();
  }
  generateImpliedEndTagsThoroughly() {
    for (; this.currentTagId !== void 0 && yDt.has(this.currentTagId);) this.pop();
  }
  generateImpliedEndTagsWithExclusion(e) {
    for (; this.currentTagId !== void 0 && this.currentTagId !== e && yDt.has(this.currentTagId);) this.pop();
  }
};
var vp;
(function (t) {
  t[t.Marker = 0] = "Marker", t[t.Element = 1] = "Element";
})(vp || (vp = {}));
var EDt = {
  type: vp.Marker
};
var iW = class {
  constructor(e) {
    this.treeAdapter = e, this.entries = [], this.bookmark = null;
  }
  _getNoahArkConditionCandidates(e, r) {
    let n = [],
      i = r.length,
      s = this.treeAdapter.getTagName(e),
      a = this.treeAdapter.getNamespaceURI(e);
    for (let o = 0; o < this.entries.length; o++) {
      let c = this.entries[o];
      if (c.type === vp.Marker) break;
      let {
        element: u
      } = c;
      if (this.treeAdapter.getTagName(u) === s && this.treeAdapter.getNamespaceURI(u) === a) {
        let x = this.treeAdapter.getAttrList(u);
        x.length === i && n.push({
          idx: o,
          attrs: x
        });
      }
    }
    return n;
  }
  _ensureNoahArkCondition(e) {
    if (this.entries.length < 3) return;
    let r = this.treeAdapter.getAttrList(e),
      n = this._getNoahArkConditionCandidates(e, r);
    if (n.length < 3) return;
    let i = new Map(r.map(a => [a.name, a.value])),
      s = 0;
    for (let a = 0; a < n.length; a++) {
      let o = n[a];
      o.attrs.every(c => i.get(c.name) === c.value) && (s += 1, s >= 3 && this.entries.splice(o.idx, 1));
    }
  }
  insertMarker() {
    this.entries.unshift(EDt);
  }
  pushElement(e, r) {
    this._ensureNoahArkCondition(e), this.entries.unshift({
      type: vp.Element,
      element: e,
      token: r
    });
  }
  insertElementAfterBookmark(e, r) {
    let n = this.entries.indexOf(this.bookmark);
    this.entries.splice(n, 0, {
      type: vp.Element,
      element: e,
      token: r
    });
  }
  removeEntry(e) {
    let r = this.entries.indexOf(e);
    r !== -1 && this.entries.splice(r, 1);
  }
  clearToLastMarker() {
    let e = this.entries.indexOf(EDt);
    e === -1 ? this.entries.length = 0 : this.entries.splice(0, e + 1);
  }
  getElementEntryInScopeWithTagName(e) {
    let r = this.entries.find(n => n.type === vp.Marker || this.treeAdapter.getTagName(n.element) === e);
    return r && r.type === vp.Element ? r : null;
  }
  getElementEntry(e) {
    return this.entries.find(r => r.type === vp.Element && r.element === e);
  }
};
var Yd = {
  createDocument() {
    return {
      nodeName: "#document",
      mode: Ac.NO_QUIRKS,
      childNodes: []
    };
  },
  createDocumentFragment() {
    return {
      nodeName: "#document-fragment",
      childNodes: []
    };
  },
  createElement(t, e, r) {
    return {
      nodeName: t,
      tagName: t,
      attrs: r,
      namespaceURI: e,
      childNodes: [],
      parentNode: null
    };
  },
  createCommentNode(t) {
    return {
      nodeName: "#comment",
      data: t,
      parentNode: null
    };
  },
  createTextNode(t) {
    return {
      nodeName: "#text",
      value: t,
      parentNode: null
    };
  },
  appendChild(t, e) {
    t.childNodes.push(e), e.parentNode = t;
  },
  insertBefore(t, e, r) {
    let n = t.childNodes.indexOf(r);
    t.childNodes.splice(n, 0, e), e.parentNode = t;
  },
  setTemplateContent(t, e) {
    t.content = e;
  },
  getTemplateContent(t) {
    return t.content;
  },
  setDocumentType(t, e, r, n) {
    let i = t.childNodes.find(s => s.nodeName === "#documentType");
    if (i) i.name = e, i.publicId = r, i.systemId = n;else {
      let s = {
        nodeName: "#documentType",
        name: e,
        publicId: r,
        systemId: n,
        parentNode: null
      };
      Yd.appendChild(t, s);
    }
  },
  setDocumentMode(t, e) {
    t.mode = e;
  },
  getDocumentMode(t) {
    return t.mode;
  },
  detachNode(t) {
    if (t.parentNode) {
      let e = t.parentNode.childNodes.indexOf(t);
      t.parentNode.childNodes.splice(e, 1), t.parentNode = null;
    }
  },
  insertText(t, e) {
    if (t.childNodes.length > 0) {
      let r = t.childNodes[t.childNodes.length - 1];
      if (Yd.isTextNode(r)) {
        r.value += e;
        return;
      }
    }
    Yd.appendChild(t, Yd.createTextNode(e));
  },
  insertTextBefore(t, e, r) {
    let n = t.childNodes[t.childNodes.indexOf(r) - 1];
    n && Yd.isTextNode(n) ? n.value += e : Yd.insertBefore(t, Yd.createTextNode(e), r);
  },
  adoptAttributes(t, e) {
    let r = new Set(t.attrs.map(n => n.name));
    for (let n = 0; n < e.length; n++) r.has(e[n].name) || t.attrs.push(e[n]);
  },
  getFirstChild(t) {
    return t.childNodes[0];
  },
  getChildNodes(t) {
    return t.childNodes;
  },
  getParentNode(t) {
    return t.parentNode;
  },
  getAttrList(t) {
    return t.attrs;
  },
  getTagName(t) {
    return t.tagName;
  },
  getNamespaceURI(t) {
    return t.namespaceURI;
  },
  getTextNodeContent(t) {
    return t.value;
  },
  getCommentNodeContent(t) {
    return t.data;
  },
  getDocumentTypeNodeName(t) {
    return t.name;
  },
  getDocumentTypeNodePublicId(t) {
    return t.publicId;
  },
  getDocumentTypeNodeSystemId(t) {
    return t.systemId;
  },
  isTextNode(t) {
    return t.nodeName === "#text";
  },
  isCommentNode(t) {
    return t.nodeName === "#comment";
  },
  isDocumentTypeNode(t) {
    return t.nodeName === "#documentType";
  },
  isElementNode(t) {
    return Object.prototype.hasOwnProperty.call(t, "tagName");
  },
  setNodeSourceCodeLocation(t, e) {
    t.sourceCodeLocation = e;
  },
  getNodeSourceCodeLocation(t) {
    return t.sourceCodeLocation;
  },
  updateNodeSourceCodeLocation(t, e) {
    t.sourceCodeLocation = {
      ...t.sourceCodeLocation,
      ...e
    };
  }
};
var IDt = "html";
var $Sn = "about:legacy-compat";
var FSn = "http://www.ibm.com/data/dtd/v11/ibmxhtml1-transitional.dtd";
var SDt = ["+//silmaril//dtd html pro v0r11 19970101//", "-//as//dtd html 3.0 aswedit + extensions//", "-//advasoft ltd//dtd html 3.0 aswedit + extensions//", "-//ietf//dtd html 2.0 level 1//", "-//ietf//dtd html 2.0 level 2//", "-//ietf//dtd html 2.0 strict level 1//", "-//ietf//dtd html 2.0 strict level 2//", "-//ietf//dtd html 2.0 strict//", "-//ietf//dtd html 2.0//", "-//ietf//dtd html 2.1e//", "-//ietf//dtd html 3.0//", "-//ietf//dtd html 3.2 final//", "-//ietf//dtd html 3.2//", "-//ietf//dtd html 3//", "-//ietf//dtd html level 0//", "-//ietf//dtd html level 1//", "-//ietf//dtd html level 2//", "-//ietf//dtd html level 3//", "-//ietf//dtd html strict level 0//", "-//ietf//dtd html strict level 1//", "-//ietf//dtd html strict level 2//", "-//ietf//dtd html strict level 3//", "-//ietf//dtd html strict//", "-//ietf//dtd html//", "-//metrius//dtd metrius presentational//", "-//microsoft//dtd internet explorer 2.0 html strict//", "-//microsoft//dtd internet explorer 2.0 html//", "-//microsoft//dtd internet explorer 2.0 tables//", "-//microsoft//dtd internet explorer 3.0 html strict//", "-//microsoft//dtd internet explorer 3.0 html//", "-//microsoft//dtd internet explorer 3.0 tables//", "-//netscape comm. corp.//dtd html//", "-//netscape comm. corp.//dtd strict html//", "-//o'reilly and associates//dtd html 2.0//", "-//o'reilly and associates//dtd html extended 1.0//", "-//o'reilly and associates//dtd html extended relaxed 1.0//", "-//sq//dtd html 2.0 hotmetal + extensions//", "-//softquad software//dtd hotmetal pro 6.0::19990601::extensions to html 4.0//", "-//softquad//dtd hotmetal pro 4.0::19971010::extensions to html 4.0//", "-//spyglass//dtd html 2.0 extended//", "-//sun microsystems corp.//dtd hotjava html//", "-//sun microsystems corp.//dtd hotjava strict html//", "-//w3c//dtd html 3 1995-03-24//", "-//w3c//dtd html 3.2 draft//", "-//w3c//dtd html 3.2 final//", "-//w3c//dtd html 3.2//", "-//w3c//dtd html 3.2s draft//", "-//w3c//dtd html 4.0 frameset//", "-//w3c//dtd html 4.0 transitional//", "-//w3c//dtd html experimental 19960712//", "-//w3c//dtd html experimental 970421//", "-//w3c//dtd w3 html//", "-//w3o//dtd w3 html 3.0//", "-//webtechs//dtd mozilla html 2.0//", "-//webtechs//dtd mozilla html//"];
var qSn = [...SDt, "-//w3c//dtd html 4.01 frameset//", "-//w3c//dtd html 4.01 transitional//"];
var jSn = new Set(["-//w3o//dtd w3 html strict 3.0//en//", "-/w3c/dtd html 4.0 transitional/en", "html"]);
var wDt = ["-//w3c//dtd xhtml 1.0 frameset//", "-//w3c//dtd xhtml 1.0 transitional//"];
var HSn = [...wDt, "-//w3c//dtd html 4.01 frameset//", "-//w3c//dtd html 4.01 transitional//"];
function vDt(t, e) {
  return e.some(r => t.startsWith(r));
}
function CDt(t) {
  return t.name === IDt && t.publicId === null && (t.systemId === null || t.systemId === $Sn);
}
function TDt(t) {
  if (t.name !== IDt) return Ac.QUIRKS;
  let {
    systemId: e
  } = t;
  if (e && e.toLowerCase() === FSn) return Ac.QUIRKS;
  let {
    publicId: r
  } = t;
  if (r !== null) {
    if (r = r.toLowerCase(), jSn.has(r)) return Ac.QUIRKS;
    let n = e === null ? qSn : SDt;
    if (vDt(r, n)) return Ac.QUIRKS;
    if (n = e === null ? wDt : HSn, vDt(r, n)) return Ac.LIMITED_QUIRKS;
  }
  return Ac.NO_QUIRKS;
}
var RDt = {
  TEXT_HTML: "text/html",
  APPLICATION_XML: "application/xhtml+xml"
};
var GSn = "definitionurl";
var QSn = "definitionURL";
var zSn = new Map(["attributeName", "attributeType", "baseFrequency", "baseProfile", "calcMode", "clipPathUnits", "diffuseConstant", "edgeMode", "filterUnits", "glyphRef", "gradientTransform", "gradientUnits", "kernelMatrix", "kernelUnitLength", "keyPoints", "keySplines", "keyTimes", "lengthAdjust", "limitingConeAngle", "markerHeight", "markerUnits", "markerWidth", "maskContentUnits", "maskUnits", "numOctaves", "pathLength", "patternContentUnits", "patternTransform", "patternUnits", "pointsAtX", "pointsAtY", "pointsAtZ", "preserveAlpha", "preserveAspectRatio", "primitiveUnits", "refX", "refY", "repeatCount", "repeatDur", "requiredExtensions", "requiredFeatures", "specularConstant", "specularExponent", "spreadMethod", "startOffset", "stdDeviation", "stitchTiles", "surfaceScale", "systemLanguage", "tableValues", "targetX", "targetY", "textLength", "viewBox", "viewTarget", "xChannelSelector", "yChannelSelector", "zoomAndPan"].map(t => [t.toLowerCase(), t]));
var YSn = new Map([["xlink:actuate", {
  prefix: "xlink",
  name: "actuate",
  namespace: rt.XLINK
}], ["xlink:arcrole", {
  prefix: "xlink",
  name: "arcrole",
  namespace: rt.XLINK
}], ["xlink:href", {
  prefix: "xlink",
  name: "href",
  namespace: rt.XLINK
}], ["xlink:role", {
  prefix: "xlink",
  name: "role",
  namespace: rt.XLINK
}], ["xlink:show", {
  prefix: "xlink",
  name: "show",
  namespace: rt.XLINK
}], ["xlink:title", {
  prefix: "xlink",
  name: "title",
  namespace: rt.XLINK
}], ["xlink:type", {
  prefix: "xlink",
  name: "type",
  namespace: rt.XLINK
}], ["xml:lang", {
  prefix: "xml",
  name: "lang",
  namespace: rt.XML
}], ["xml:space", {
  prefix: "xml",
  name: "space",
  namespace: rt.XML
}], ["xmlns", {
  prefix: "",
  name: "xmlns",
  namespace: rt.XMLNS
}], ["xmlns:xlink", {
  prefix: "xmlns",
  name: "xlink",
  namespace: rt.XMLNS
}]]);
var KSn = new Map(["altGlyph", "altGlyphDef", "altGlyphItem", "animateColor", "animateMotion", "animateTransform", "clipPath", "feBlend", "feColorMatrix", "feComponentTransfer", "feComposite", "feConvolveMatrix", "feDiffuseLighting", "feDisplacementMap", "feDistantLight", "feFlood", "feFuncA", "feFuncB", "feFuncG", "feFuncR", "feGaussianBlur", "feImage", "feMerge", "feMergeNode", "feMorphology", "feOffset", "fePointLight", "feSpecularLighting", "feSpotLight", "feTile", "feTurbulence", "foreignObject", "glyphRef", "linearGradient", "radialGradient", "textPath"].map(t => [t.toLowerCase(), t]));
var WSn = new Set([B.B, B.BIG, B.BLOCKQUOTE, B.BODY, B.BR, B.CENTER, B.CODE, B.DD, B.DIV, B.DL, B.DT, B.EM, B.EMBED, B.H1, B.H2, B.H3, B.H4, B.H5, B.H6, B.HEAD, B.HR, B.I, B.IMG, B.LI, B.LISTING, B.MENU, B.META, B.NOBR, B.OL, B.P, B.PRE, B.RUBY, B.S, B.SMALL, B.SPAN, B.STRONG, B.STRIKE, B.SUB, B.SUP, B.TABLE, B.TT, B.U, B.UL, B.VAR]);
function NDt(t) {
  let e = t.tagID;
  return e === B.FONT && t.attrs.some(({
    name: n
  }) => n === rm.COLOR || n === rm.SIZE || n === rm.FACE) || WSn.has(e);
}
function GRe(t) {
  for (let e = 0; e < t.attrs.length; e++) if (t.attrs[e].name === GSn) {
    t.attrs[e].name = QSn;
    break;
  }
}
function QRe(t) {
  for (let e = 0; e < t.attrs.length; e++) {
    let r = zSn.get(t.attrs[e].name);
    r != null && (t.attrs[e].name = r);
  }
}
function sW(t) {
  for (let e = 0; e < t.attrs.length; e++) {
    let r = YSn.get(t.attrs[e].name);
    r && (t.attrs[e].prefix = r.prefix, t.attrs[e].name = r.name, t.attrs[e].namespace = r.namespace);
  }
}
function DDt(t) {
  let e = KSn.get(t.tagName);
  e != null && (t.tagName = e, t.tagID = f7(t.tagName));
}
function JSn(t, e) {
  return e === rt.MATHML && (t === B.MI || t === B.MO || t === B.MN || t === B.MS || t === B.MTEXT);
}
function XSn(t, e, r) {
  if (e === rt.MATHML && t === B.ANNOTATION_XML) {
    for (let n = 0; n < r.length; n++) if (r[n].name === rm.ENCODING) {
      let i = r[n].value.toLowerCase();
      return i === RDt.TEXT_HTML || i === RDt.APPLICATION_XML;
    }
  }
  return e === rt.SVG && (t === B.FOREIGN_OBJECT || t === B.DESC || t === B.TITLE);
}
function PDt(t, e, r, n) {
  return (!n || n === rt.HTML) && XSn(t, e, r) || (!n || n === rt.MATHML) && JSn(t, e);
}
var ZSn = "hidden";
var ewn = 8;
var twn = 3;
var be;
(function (t) {
  t[t.INITIAL = 0] = "INITIAL", t[t.BEFORE_HTML = 1] = "BEFORE_HTML", t[t.BEFORE_HEAD = 2] = "BEFORE_HEAD", t[t.IN_HEAD = 3] = "IN_HEAD", t[t.IN_HEAD_NO_SCRIPT = 4] = "IN_HEAD_NO_SCRIPT", t[t.AFTER_HEAD = 5] = "AFTER_HEAD", t[t.IN_BODY = 6] = "IN_BODY", t[t.TEXT = 7] = "TEXT", t[t.IN_TABLE = 8] = "IN_TABLE", t[t.IN_TABLE_TEXT = 9] = "IN_TABLE_TEXT", t[t.IN_CAPTION = 10] = "IN_CAPTION", t[t.IN_COLUMN_GROUP = 11] = "IN_COLUMN_GROUP", t[t.IN_TABLE_BODY = 12] = "IN_TABLE_BODY", t[t.IN_ROW = 13] = "IN_ROW", t[t.IN_CELL = 14] = "IN_CELL", t[t.IN_SELECT = 15] = "IN_SELECT", t[t.IN_SELECT_IN_TABLE = 16] = "IN_SELECT_IN_TABLE", t[t.IN_TEMPLATE = 17] = "IN_TEMPLATE", t[t.AFTER_BODY = 18] = "AFTER_BODY", t[t.IN_FRAMESET = 19] = "IN_FRAMESET", t[t.AFTER_FRAMESET = 20] = "AFTER_FRAMESET", t[t.AFTER_AFTER_BODY = 21] = "AFTER_AFTER_BODY", t[t.AFTER_AFTER_FRAMESET = 22] = "AFTER_AFTER_FRAMESET";
})(be || (be = {}));
var rwn = {
  startLine: -1,
  startCol: -1,
  startOffset: -1,
  endLine: -1,
  endCol: -1,
  endOffset: -1
};
var LDt = new Set([B.TABLE, B.TBODY, B.TFOOT, B.THEAD, B.TR]);
var kDt = {
  scriptingEnabled: !0,
  sourceCodeLocationInfo: !1,
  treeAdapter: Yd,
  onParseError: null
};
var YS = class {
  constructor(e, r, n = null, i = null) {
    this.fragmentContext = n, this.scriptHandler = i, this.currentToken = null, this.stopped = !1, this.insertionMode = be.INITIAL, this.originalInsertionMode = be.INITIAL, this.headElement = null, this.formElement = null, this.currentNotInHTML = !1, this.tmplInsertionModeStack = [], this.pendingCharacterTokens = [], this.hasNonWhitespacePendingCharacterToken = !1, this.framesetOk = !0, this.skipNextNewLine = !1, this.fosterParentingEnabled = !1, this.options = {
      ...kDt,
      ...e
    }, this.treeAdapter = this.options.treeAdapter, this.onParseError = this.options.onParseError, this.onParseError && (this.options.sourceCodeLocationInfo = !0), this.document = r ?? this.treeAdapter.createDocument(), this.tokenizer = new vO(this.options, this), this.activeFormattingElements = new iW(this.treeAdapter), this.fragmentContextID = n ? f7(this.treeAdapter.getTagName(n)) : B.UNKNOWN, this._setContextModes(n ?? this.document, this.fragmentContextID), this.openElements = new nW(this.document, this.treeAdapter, this);
  }
  static parse(e, r) {
    let n = new this(r);
    return n.tokenizer.write(e, !0), n.document;
  }
  static getFragmentParser(e, r) {
    let n = {
      ...kDt,
      ...r
    };
    e ?? (e = n.treeAdapter.createElement(Be.TEMPLATE, rt.HTML, []));
    let i = n.treeAdapter.createElement("documentmock", rt.HTML, []),
      s = new this(n, i, e);
    return s.fragmentContextID === B.TEMPLATE && s.tmplInsertionModeStack.unshift(be.IN_TEMPLATE), s._initTokenizerForFragmentParsing(), s._insertFakeRootElement(), s._resetInsertionMode(), s._findFormInFragmentContext(), s;
  }
  getFragment() {
    let e = this.treeAdapter.getFirstChild(this.document),
      r = this.treeAdapter.createDocumentFragment();
    return this._adoptNodes(e, r), r;
  }
  _err(e, r, n) {
    var i;
    if (!this.onParseError) return;
    let s = (i = e.location) !== null && i !== void 0 ? i : rwn,
      a = {
        code: r,
        startLine: s.startLine,
        startCol: s.startCol,
        startOffset: s.startOffset,
        endLine: n ? s.startLine : s.endLine,
        endCol: n ? s.startCol : s.endCol,
        endOffset: n ? s.startOffset : s.endOffset
      };
    this.onParseError(a);
  }
  onItemPush(e, r, n) {
    var i, s;
    (s = (i = this.treeAdapter).onItemPush) === null || s === void 0 || s.call(i, e), n && this.openElements.stackTop > 0 && this._setContextModes(e, r);
  }
  onItemPop(e, r) {
    var n, i;
    if (this.options.sourceCodeLocationInfo && this._setEndLocation(e, this.currentToken), (i = (n = this.treeAdapter).onItemPop) === null || i === void 0 || i.call(n, e, this.openElements.current), r) {
      let s, a;
      this.openElements.stackTop === 0 && this.fragmentContext ? (s = this.fragmentContext, a = this.fragmentContextID) : {
        current: s,
        currentTagId: a
      } = this.openElements, this._setContextModes(s, a);
    }
  }
  _setContextModes(e, r) {
    let n = e === this.document || e && this.treeAdapter.getNamespaceURI(e) === rt.HTML;
    this.currentNotInHTML = !n, this.tokenizer.inForeignNode = !n && e !== void 0 && r !== void 0 && !this._isIntegrationPoint(r, e);
  }
  _switchToTextParsing(e, r) {
    this._insertElement(e, rt.HTML), this.tokenizer.state = r, this.originalInsertionMode = this.insertionMode, this.insertionMode = be.TEXT;
  }
  switchToPlaintextParsing() {
    this.insertionMode = be.TEXT, this.originalInsertionMode = be.IN_BODY, this.tokenizer.state = _c.PLAINTEXT;
  }
  _getAdjustedCurrentElement() {
    return this.openElements.stackTop === 0 && this.fragmentContext ? this.fragmentContext : this.openElements.current;
  }
  _findFormInFragmentContext() {
    let e = this.fragmentContext;
    for (; e;) {
      if (this.treeAdapter.getTagName(e) === Be.FORM) {
        this.formElement = e;
        break;
      }
      e = this.treeAdapter.getParentNode(e);
    }
  }
  _initTokenizerForFragmentParsing() {
    if (!(!this.fragmentContext || this.treeAdapter.getNamespaceURI(this.fragmentContext) !== rt.HTML)) switch (this.fragmentContextID) {
      case B.TITLE:
      case B.TEXTAREA:
        {
          this.tokenizer.state = _c.RCDATA;
          break;
        }
      case B.STYLE:
      case B.XMP:
      case B.IFRAME:
      case B.NOEMBED:
      case B.NOFRAMES:
      case B.NOSCRIPT:
        {
          this.tokenizer.state = _c.RAWTEXT;
          break;
        }
      case B.SCRIPT:
        {
          this.tokenizer.state = _c.SCRIPT_DATA;
          break;
        }
      case B.PLAINTEXT:
        {
          this.tokenizer.state = _c.PLAINTEXT;
          break;
        }
      default:
    }
  }
  _setDocumentType(e) {
    let r = e.name || "",
      n = e.publicId || "",
      i = e.systemId || "";
    if (this.treeAdapter.setDocumentType(this.document, r, n, i), e.location) {
      let a = this.treeAdapter.getChildNodes(this.document).find(o => this.treeAdapter.isDocumentTypeNode(o));
      a && this.treeAdapter.setNodeSourceCodeLocation(a, e.location);
    }
  }
  _attachElementToTree(e, r) {
    if (this.options.sourceCodeLocationInfo) {
      let n = r && {
        ...r,
        startTag: r
      };
      this.treeAdapter.setNodeSourceCodeLocation(e, n);
    }
    if (this._shouldFosterParentOnInsertion()) this._fosterParentElement(e);else {
      let n = this.openElements.currentTmplContentOrNode;
      this.treeAdapter.appendChild(n ?? this.document, e);
    }
  }
  _appendElement(e, r) {
    let n = this.treeAdapter.createElement(e.tagName, r, e.attrs);
    this._attachElementToTree(n, e.location);
  }
  _insertElement(e, r) {
    let n = this.treeAdapter.createElement(e.tagName, r, e.attrs);
    this._attachElementToTree(n, e.location), this.openElements.push(n, e.tagID);
  }
  _insertFakeElement(e, r) {
    let n = this.treeAdapter.createElement(e, rt.HTML, []);
    this._attachElementToTree(n, null), this.openElements.push(n, r);
  }
  _insertTemplate(e) {
    let r = this.treeAdapter.createElement(e.tagName, rt.HTML, e.attrs),
      n = this.treeAdapter.createDocumentFragment();
    this.treeAdapter.setTemplateContent(r, n), this._attachElementToTree(r, e.location), this.openElements.push(r, e.tagID), this.options.sourceCodeLocationInfo && this.treeAdapter.setNodeSourceCodeLocation(n, null);
  }
  _insertFakeRootElement() {
    let e = this.treeAdapter.createElement(Be.HTML, rt.HTML, []);
    this.options.sourceCodeLocationInfo && this.treeAdapter.setNodeSourceCodeLocation(e, null), this.treeAdapter.appendChild(this.openElements.current, e), this.openElements.push(e, B.HTML);
  }
  _appendCommentNode(e, r) {
    let n = this.treeAdapter.createCommentNode(e.data);
    this.treeAdapter.appendChild(r, n), this.options.sourceCodeLocationInfo && this.treeAdapter.setNodeSourceCodeLocation(n, e.location);
  }
  _insertCharacters(e) {
    let r, n;
    if (this._shouldFosterParentOnInsertion() ? ({
      parent: r,
      beforeElement: n
    } = this._findFosterParentingLocation(), n ? this.treeAdapter.insertTextBefore(r, e.chars, n) : this.treeAdapter.insertText(r, e.chars)) : (r = this.openElements.currentTmplContentOrNode, this.treeAdapter.insertText(r, e.chars)), !e.location) return;
    let i = this.treeAdapter.getChildNodes(r),
      s = n ? i.lastIndexOf(n) : i.length,
      a = i[s - 1];
    if (this.treeAdapter.getNodeSourceCodeLocation(a)) {
      let {
        endLine: c,
        endCol: u,
        endOffset: x
      } = e.location;
      this.treeAdapter.updateNodeSourceCodeLocation(a, {
        endLine: c,
        endCol: u,
        endOffset: x
      });
    } else this.options.sourceCodeLocationInfo && this.treeAdapter.setNodeSourceCodeLocation(a, e.location);
  }
  _adoptNodes(e, r) {
    for (let n = this.treeAdapter.getFirstChild(e); n; n = this.treeAdapter.getFirstChild(e)) this.treeAdapter.detachNode(n), this.treeAdapter.appendChild(r, n);
  }
  _setEndLocation(e, r) {
    if (this.treeAdapter.getNodeSourceCodeLocation(e) && r.location) {
      let n = r.location,
        i = this.treeAdapter.getTagName(e),
        s = r.type === $n.END_TAG && i === r.tagName ? {
          endTag: {
            ...n
          },
          endLine: n.endLine,
          endCol: n.endCol,
          endOffset: n.endOffset
        } : {
          endLine: n.startLine,
          endCol: n.startCol,
          endOffset: n.startOffset
        };
      this.treeAdapter.updateNodeSourceCodeLocation(e, s);
    }
  }
  shouldProcessStartTagTokenInForeignContent(e) {
    if (!this.currentNotInHTML) return !1;
    let r, n;
    return this.openElements.stackTop === 0 && this.fragmentContext ? (r = this.fragmentContext, n = this.fragmentContextID) : {
      current: r,
      currentTagId: n
    } = this.openElements, e.tagID === B.SVG && this.treeAdapter.getTagName(r) === Be.ANNOTATION_XML && this.treeAdapter.getNamespaceURI(r) === rt.MATHML ? !1 : this.tokenizer.inForeignNode || (e.tagID === B.MGLYPH || e.tagID === B.MALIGNMARK) && n !== void 0 && !this._isIntegrationPoint(n, r, rt.HTML);
  }
  _processToken(e) {
    switch (e.type) {
      case $n.CHARACTER:
        {
          this.onCharacter(e);
          break;
        }
      case $n.NULL_CHARACTER:
        {
          this.onNullCharacter(e);
          break;
        }
      case $n.COMMENT:
        {
          this.onComment(e);
          break;
        }
      case $n.DOCTYPE:
        {
          this.onDoctype(e);
          break;
        }
      case $n.START_TAG:
        {
          this._processStartTag(e);
          break;
        }
      case $n.END_TAG:
        {
          this.onEndTag(e);
          break;
        }
      case $n.EOF:
        {
          this.onEof(e);
          break;
        }
      case $n.WHITESPACE_CHARACTER:
        {
          this.onWhitespaceCharacter(e);
          break;
        }
    }
  }
  _isIntegrationPoint(e, r, n) {
    let i = this.treeAdapter.getNamespaceURI(r),
      s = this.treeAdapter.getAttrList(r);
    return PDt(e, i, s, n);
  }
  _reconstructActiveFormattingElements() {
    let e = this.activeFormattingElements.entries.length;
    if (e) {
      let r = this.activeFormattingElements.entries.findIndex(i => i.type === vp.Marker || this.openElements.contains(i.element)),
        n = r === -1 ? e - 1 : r - 1;
      for (let i = n; i >= 0; i--) {
        let s = this.activeFormattingElements.entries[i];
        this._insertElement(s.token, this.treeAdapter.getNamespaceURI(s.element)), s.element = this.openElements.current;
      }
    }
  }
  _closeTableCell() {
    this.openElements.generateImpliedEndTags(), this.openElements.popUntilTableCellPopped(), this.activeFormattingElements.clearToLastMarker(), this.insertionMode = be.IN_ROW;
  }
  _closePElement() {
    this.openElements.generateImpliedEndTagsWithExclusion(B.P), this.openElements.popUntilTagNamePopped(B.P);
  }
  _resetInsertionMode() {
    for (let e = this.openElements.stackTop; e >= 0; e--) switch (e === 0 && this.fragmentContext ? this.fragmentContextID : this.openElements.tagIDs[e]) {
      case B.TR:
        {
          this.insertionMode = be.IN_ROW;
          return;
        }
      case B.TBODY:
      case B.THEAD:
      case B.TFOOT:
        {
          this.insertionMode = be.IN_TABLE_BODY;
          return;
        }
      case B.CAPTION:
        {
          this.insertionMode = be.IN_CAPTION;
          return;
        }
      case B.COLGROUP:
        {
          this.insertionMode = be.IN_COLUMN_GROUP;
          return;
        }
      case B.TABLE:
        {
          this.insertionMode = be.IN_TABLE;
          return;
        }
      case B.BODY:
        {
          this.insertionMode = be.IN_BODY;
          return;
        }
      case B.FRAMESET:
        {
          this.insertionMode = be.IN_FRAMESET;
          return;
        }
      case B.SELECT:
        {
          this._resetInsertionModeForSelect(e);
          return;
        }
      case B.TEMPLATE:
        {
          this.insertionMode = this.tmplInsertionModeStack[0];
          return;
        }
      case B.HTML:
        {
          this.insertionMode = this.headElement ? be.AFTER_HEAD : be.BEFORE_HEAD;
          return;
        }
      case B.TD:
      case B.TH:
        {
          if (e > 0) {
            this.insertionMode = be.IN_CELL;
            return;
          }
          break;
        }
      case B.HEAD:
        {
          if (e > 0) {
            this.insertionMode = be.IN_HEAD;
            return;
          }
          break;
        }
    }
    this.insertionMode = be.IN_BODY;
  }
  _resetInsertionModeForSelect(e) {
    if (e > 0) for (let r = e - 1; r > 0; r--) {
      let n = this.openElements.tagIDs[r];
      if (n === B.TEMPLATE) break;
      if (n === B.TABLE) {
        this.insertionMode = be.IN_SELECT_IN_TABLE;
        return;
      }
    }
    this.insertionMode = be.IN_SELECT;
  }
  _isElementCausesFosterParenting(e) {
    return LDt.has(e);
  }
  _shouldFosterParentOnInsertion() {
    return this.fosterParentingEnabled && this.openElements.currentTagId !== void 0 && this._isElementCausesFosterParenting(this.openElements.currentTagId);
  }
  _findFosterParentingLocation() {
    for (let e = this.openElements.stackTop; e >= 0; e--) {
      let r = this.openElements.items[e];
      switch (this.openElements.tagIDs[e]) {
        case B.TEMPLATE:
          {
            if (this.treeAdapter.getNamespaceURI(r) === rt.HTML) return {
              parent: this.treeAdapter.getTemplateContent(r),
              beforeElement: null
            };
            break;
          }
        case B.TABLE:
          {
            let n = this.treeAdapter.getParentNode(r);
            return n ? {
              parent: n,
              beforeElement: r
            } : {
              parent: this.openElements.items[e - 1],
              beforeElement: null
            };
          }
        default:
      }
    }
    return {
      parent: this.openElements.items[0],
      beforeElement: null
    };
  }
  _fosterParentElement(e) {
    let r = this._findFosterParentingLocation();
    r.beforeElement ? this.treeAdapter.insertBefore(r.parent, e, r.beforeElement) : this.treeAdapter.appendChild(r.parent, e);
  }
  _isSpecialElement(e, r) {
    let n = this.treeAdapter.getNamespaceURI(e);
    return HRe[n].has(r);
  }
  onCharacter(e) {
    if (this.skipNextNewLine = !1, this.tokenizer.inForeignNode) {
      PCn(this, e);
      return;
    }
    switch (this.insertionMode) {
      case be.INITIAL:
        {
          IO(this, e);
          break;
        }
      case be.BEFORE_HTML:
        {
          wO(this, e);
          break;
        }
      case be.BEFORE_HEAD:
        {
          CO(this, e);
          break;
        }
      case be.IN_HEAD:
        {
          TO(this, e);
          break;
        }
      case be.IN_HEAD_NO_SCRIPT:
        {
          RO(this, e);
          break;
        }
      case be.AFTER_HEAD:
        {
          NO(this, e);
          break;
        }
      case be.IN_BODY:
      case be.IN_CAPTION:
      case be.IN_CELL:
      case be.IN_TEMPLATE:
        {
          $Dt(this, e);
          break;
        }
      case be.TEXT:
      case be.IN_SELECT:
      case be.IN_SELECT_IN_TABLE:
        {
          this._insertCharacters(e);
          break;
        }
      case be.IN_TABLE:
      case be.IN_TABLE_BODY:
      case be.IN_ROW:
        {
          zRe(this, e);
          break;
        }
      case be.IN_TABLE_TEXT:
        {
          GDt(this, e);
          break;
        }
      case be.IN_COLUMN_GROUP:
        {
          oW(this, e);
          break;
        }
      case be.AFTER_BODY:
        {
          cW(this, e);
          break;
        }
      case be.AFTER_AFTER_BODY:
        {
          aW(this, e);
          break;
        }
      default:
    }
  }
  onNullCharacter(e) {
    if (this.skipNextNewLine = !1, this.tokenizer.inForeignNode) {
      DCn(this, e);
      return;
    }
    switch (this.insertionMode) {
      case be.INITIAL:
        {
          IO(this, e);
          break;
        }
      case be.BEFORE_HTML:
        {
          wO(this, e);
          break;
        }
      case be.BEFORE_HEAD:
        {
          CO(this, e);
          break;
        }
      case be.IN_HEAD:
        {
          TO(this, e);
          break;
        }
      case be.IN_HEAD_NO_SCRIPT:
        {
          RO(this, e);
          break;
        }
      case be.AFTER_HEAD:
        {
          NO(this, e);
          break;
        }
      case be.TEXT:
        {
          this._insertCharacters(e);
          break;
        }
      case be.IN_TABLE:
      case be.IN_TABLE_BODY:
      case be.IN_ROW:
        {
          zRe(this, e);
          break;
        }
      case be.IN_COLUMN_GROUP:
        {
          oW(this, e);
          break;
        }
      case be.AFTER_BODY:
        {
          cW(this, e);
          break;
        }
      case be.AFTER_AFTER_BODY:
        {
          aW(this, e);
          break;
        }
      default:
    }
  }
  onComment(e) {
    if (this.skipNextNewLine = !1, this.currentNotInHTML) {
      YRe(this, e);
      return;
    }
    switch (this.insertionMode) {
      case be.INITIAL:
      case be.BEFORE_HTML:
      case be.BEFORE_HEAD:
      case be.IN_HEAD:
      case be.IN_HEAD_NO_SCRIPT:
      case be.AFTER_HEAD:
      case be.IN_BODY:
      case be.IN_TABLE:
      case be.IN_CAPTION:
      case be.IN_COLUMN_GROUP:
      case be.IN_TABLE_BODY:
      case be.IN_ROW:
      case be.IN_CELL:
      case be.IN_SELECT:
      case be.IN_SELECT_IN_TABLE:
      case be.IN_TEMPLATE:
      case be.IN_FRAMESET:
      case be.AFTER_FRAMESET:
        {
          YRe(this, e);
          break;
        }
      case be.IN_TABLE_TEXT:
        {
          SO(this, e);
          break;
        }
      case be.AFTER_BODY:
        {
          uwn(this, e);
          break;
        }
      case be.AFTER_AFTER_BODY:
      case be.AFTER_AFTER_FRAMESET:
        {
          xwn(this, e);
          break;
        }
      default:
    }
  }
  onDoctype(e) {
    switch (this.skipNextNewLine = !1, this.insertionMode) {
      case be.INITIAL:
        {
          lwn(this, e);
          break;
        }
      case be.BEFORE_HEAD:
      case be.IN_HEAD:
      case be.IN_HEAD_NO_SCRIPT:
      case be.AFTER_HEAD:
        {
          this._err(e, je.misplacedDoctype);
          break;
        }
      case be.IN_TABLE_TEXT:
        {
          SO(this, e);
          break;
        }
      default:
    }
  }
  onStartTag(e) {
    this.skipNextNewLine = !1, this.currentToken = e, this._processStartTag(e), e.selfClosing && !e.ackSelfClosing && this._err(e, je.nonVoidHtmlElementStartTagWithTrailingSolidus);
  }
  _processStartTag(e) {
    this.shouldProcessStartTagTokenInForeignContent(e) ? OCn(this, e) : this._startTagOutsideForeignContent(e);
  }
  _startTagOutsideForeignContent(e) {
    switch (this.insertionMode) {
      case be.INITIAL:
        {
          IO(this, e);
          break;
        }
      case be.BEFORE_HTML:
        {
          dwn(this, e);
          break;
        }
      case be.BEFORE_HEAD:
        {
          pwn(this, e);
          break;
        }
      case be.IN_HEAD:
        {
          Ip(this, e);
          break;
        }
      case be.IN_HEAD_NO_SCRIPT:
        {
          gwn(this, e);
          break;
        }
      case be.AFTER_HEAD:
        {
          bwn(this, e);
          break;
        }
      case be.IN_BODY:
        {
          Ec(this, e);
          break;
        }
      case be.IN_TABLE:
        {
          KS(this, e);
          break;
        }
      case be.IN_TABLE_TEXT:
        {
          SO(this, e);
          break;
        }
      case be.IN_CAPTION:
        {
          hCn(this, e);
          break;
        }
      case be.IN_COLUMN_GROUP:
        {
          XRe(this, e);
          break;
        }
      case be.IN_TABLE_BODY:
        {
          lW(this, e);
          break;
        }
      case be.IN_ROW:
        {
          dW(this, e);
          break;
        }
      case be.IN_CELL:
        {
          yCn(this, e);
          break;
        }
      case be.IN_SELECT:
        {
          YDt(this, e);
          break;
        }
      case be.IN_SELECT_IN_TABLE:
        {
          ACn(this, e);
          break;
        }
      case be.IN_TEMPLATE:
        {
          ECn(this, e);
          break;
        }
      case be.AFTER_BODY:
        {
          ICn(this, e);
          break;
        }
      case be.IN_FRAMESET:
        {
          SCn(this, e);
          break;
        }
      case be.AFTER_FRAMESET:
        {
          CCn(this, e);
          break;
        }
      case be.AFTER_AFTER_BODY:
        {
          RCn(this, e);
          break;
        }
      case be.AFTER_AFTER_FRAMESET:
        {
          NCn(this, e);
          break;
        }
      default:
    }
  }
  onEndTag(e) {
    this.skipNextNewLine = !1, this.currentToken = e, this.currentNotInHTML ? kCn(this, e) : this._endTagOutsideForeignContent(e);
  }
  _endTagOutsideForeignContent(e) {
    switch (this.insertionMode) {
      case be.INITIAL:
        {
          IO(this, e);
          break;
        }
      case be.BEFORE_HTML:
        {
          fwn(this, e);
          break;
        }
      case be.BEFORE_HEAD:
        {
          hwn(this, e);
          break;
        }
      case be.IN_HEAD:
        {
          mwn(this, e);
          break;
        }
      case be.IN_HEAD_NO_SCRIPT:
        {
          ywn(this, e);
          break;
        }
      case be.AFTER_HEAD:
        {
          Awn(this, e);
          break;
        }
      case be.IN_BODY:
        {
          xW(this, e);
          break;
        }
      case be.TEXT:
        {
          sCn(this, e);
          break;
        }
      case be.IN_TABLE:
        {
          DO(this, e);
          break;
        }
      case be.IN_TABLE_TEXT:
        {
          SO(this, e);
          break;
        }
      case be.IN_CAPTION:
        {
          mCn(this, e);
          break;
        }
      case be.IN_COLUMN_GROUP:
        {
          gCn(this, e);
          break;
        }
      case be.IN_TABLE_BODY:
        {
          KRe(this, e);
          break;
        }
      case be.IN_ROW:
        {
          zDt(this, e);
          break;
        }
      case be.IN_CELL:
        {
          bCn(this, e);
          break;
        }
      case be.IN_SELECT:
        {
          KDt(this, e);
          break;
        }
      case be.IN_SELECT_IN_TABLE:
        {
          _Cn(this, e);
          break;
        }
      case be.IN_TEMPLATE:
        {
          vCn(this, e);
          break;
        }
      case be.AFTER_BODY:
        {
          JDt(this, e);
          break;
        }
      case be.IN_FRAMESET:
        {
          wCn(this, e);
          break;
        }
      case be.AFTER_FRAMESET:
        {
          TCn(this, e);
          break;
        }
      case be.AFTER_AFTER_BODY:
        {
          aW(this, e);
          break;
        }
      default:
    }
  }
  onEof(e) {
    switch (this.insertionMode) {
      case be.INITIAL:
        {
          IO(this, e);
          break;
        }
      case be.BEFORE_HTML:
        {
          wO(this, e);
          break;
        }
      case be.BEFORE_HEAD:
        {
          CO(this, e);
          break;
        }
      case be.IN_HEAD:
        {
          TO(this, e);
          break;
        }
      case be.IN_HEAD_NO_SCRIPT:
        {
          RO(this, e);
          break;
        }
      case be.AFTER_HEAD:
        {
          NO(this, e);
          break;
        }
      case be.IN_BODY:
      case be.IN_TABLE:
      case be.IN_CAPTION:
      case be.IN_COLUMN_GROUP:
      case be.IN_TABLE_BODY:
      case be.IN_ROW:
      case be.IN_CELL:
      case be.IN_SELECT:
      case be.IN_SELECT_IN_TABLE:
        {
          HDt(this, e);
          break;
        }
      case be.TEXT:
        {
          aCn(this, e);
          break;
        }
      case be.IN_TABLE_TEXT:
        {
          SO(this, e);
          break;
        }
      case be.IN_TEMPLATE:
        {
          WDt(this, e);
          break;
        }
      case be.AFTER_BODY:
      case be.IN_FRAMESET:
      case be.AFTER_FRAMESET:
      case be.AFTER_AFTER_BODY:
      case be.AFTER_AFTER_FRAMESET:
        {
          JRe(this, e);
          break;
        }
      default:
    }
  }
  onWhitespaceCharacter(e) {
    if (this.skipNextNewLine && (this.skipNextNewLine = !1, e.chars.charCodeAt(0) === le.LINE_FEED)) {
      if (e.chars.length === 1) return;
      e.chars = e.chars.substr(1);
    }
    if (this.tokenizer.inForeignNode) {
      this._insertCharacters(e);
      return;
    }
    switch (this.insertionMode) {
      case be.IN_HEAD:
      case be.IN_HEAD_NO_SCRIPT:
      case be.AFTER_HEAD:
      case be.TEXT:
      case be.IN_COLUMN_GROUP:
      case be.IN_SELECT:
      case be.IN_SELECT_IN_TABLE:
      case be.IN_FRAMESET:
      case be.AFTER_FRAMESET:
        {
          this._insertCharacters(e);
          break;
        }
      case be.IN_BODY:
      case be.IN_CAPTION:
      case be.IN_CELL:
      case be.IN_TEMPLATE:
      case be.AFTER_BODY:
      case be.AFTER_AFTER_BODY:
      case be.AFTER_AFTER_FRAMESET:
        {
          UDt(this, e);
          break;
        }
      case be.IN_TABLE:
      case be.IN_TABLE_BODY:
      case be.IN_ROW:
        {
          zRe(this, e);
          break;
        }
      case be.IN_TABLE_TEXT:
        {
          VDt(this, e);
          break;
        }
      default:
    }
  }
};
function nwn(t, e) {
  let r = t.activeFormattingElements.getElementEntryInScopeWithTagName(e.tagName);
  return r ? t.openElements.contains(r.element) ? t.openElements.hasInScope(e.tagID) || (r = null) : (t.activeFormattingElements.removeEntry(r), r = null) : jDt(t, e), r;
}
function iwn(t, e) {
  let r = null,
    n = t.openElements.stackTop;
  for (; n >= 0; n--) {
    let i = t.openElements.items[n];
    if (i === e.element) break;
    t._isSpecialElement(i, t.openElements.tagIDs[n]) && (r = i);
  }
  return r || (t.openElements.shortenToLength(Math.max(n, 0)), t.activeFormattingElements.removeEntry(e)), r;
}
function swn(t, e, r) {
  let n = e,
    i = t.openElements.getCommonAncestor(e);
  for (let s = 0, a = i; a !== r; s++, a = i) {
    i = t.openElements.getCommonAncestor(a);
    let o = t.activeFormattingElements.getElementEntry(a),
      c = o && s >= twn;
    !o || c ? (c && t.activeFormattingElements.removeEntry(o), t.openElements.remove(a)) : (a = awn(t, o), n === e && (t.activeFormattingElements.bookmark = o), t.treeAdapter.detachNode(n), t.treeAdapter.appendChild(a, n), n = a);
  }
  return n;
}
function awn(t, e) {
  let r = t.treeAdapter.getNamespaceURI(e.element),
    n = t.treeAdapter.createElement(e.token.tagName, r, e.token.attrs);
  return t.openElements.replace(e.element, n), e.element = n, n;
}
function own(t, e, r) {
  let n = t.treeAdapter.getTagName(e),
    i = f7(n);
  if (t._isElementCausesFosterParenting(i)) t._fosterParentElement(r);else {
    let s = t.treeAdapter.getNamespaceURI(e);
    i === B.TEMPLATE && s === rt.HTML && (e = t.treeAdapter.getTemplateContent(e)), t.treeAdapter.appendChild(e, r);
  }
}
function cwn(t, e, r) {
  let n = t.treeAdapter.getNamespaceURI(r.element),
    {
      token: i
    } = r,
    s = t.treeAdapter.createElement(i.tagName, n, i.attrs);
  t._adoptNodes(e, s), t.treeAdapter.appendChild(e, s), t.activeFormattingElements.insertElementAfterBookmark(s, i), t.activeFormattingElements.removeEntry(r), t.openElements.remove(r.element), t.openElements.insertAfter(e, s, i.tagID);
}
function WRe(t, e) {
  for (let r = 0; r < ewn; r++) {
    let n = nwn(t, e);
    if (!n) break;
    let i = iwn(t, n);
    if (!i) break;
    t.activeFormattingElements.bookmark = n;
    let s = swn(t, i, n.element),
      a = t.openElements.getCommonAncestor(n.element);
    t.treeAdapter.detachNode(s), a && own(t, a, s), cwn(t, i, n);
  }
}
function YRe(t, e) {
  t._appendCommentNode(e, t.openElements.currentTmplContentOrNode);
}
function uwn(t, e) {
  t._appendCommentNode(e, t.openElements.items[0]);
}
function xwn(t, e) {
  t._appendCommentNode(e, t.document);
}
function JRe(t, e) {
  if (t.stopped = !0, e.location) {
    let r = t.fragmentContext ? 0 : 2;
    for (let n = t.openElements.stackTop; n >= r; n--) t._setEndLocation(t.openElements.items[n], e);
    if (!t.fragmentContext && t.openElements.stackTop >= 0) {
      let n = t.openElements.items[0],
        i = t.treeAdapter.getNodeSourceCodeLocation(n);
      if (i && !i.endTag && (t._setEndLocation(n, e), t.openElements.stackTop >= 1)) {
        let s = t.openElements.items[1],
          a = t.treeAdapter.getNodeSourceCodeLocation(s);
        a && !a.endTag && t._setEndLocation(s, e);
      }
    }
  }
}
function lwn(t, e) {
  t._setDocumentType(e);
  let r = e.forceQuirks ? Ac.QUIRKS : TDt(e);
  CDt(e) || t._err(e, je.nonConformingDoctype), t.treeAdapter.setDocumentMode(t.document, r), t.insertionMode = be.BEFORE_HTML;
}
function IO(t, e) {
  t._err(e, je.missingDoctype, !0), t.treeAdapter.setDocumentMode(t.document, Ac.QUIRKS), t.insertionMode = be.BEFORE_HTML, t._processToken(e);
}
function dwn(t, e) {
  e.tagID === B.HTML ? (t._insertElement(e, rt.HTML), t.insertionMode = be.BEFORE_HEAD) : wO(t, e);
}
function fwn(t, e) {
  let r = e.tagID;
  (r === B.HTML || r === B.HEAD || r === B.BODY || r === B.BR) && wO(t, e);
}
function wO(t, e) {
  t._insertFakeRootElement(), t.insertionMode = be.BEFORE_HEAD, t._processToken(e);
}
function pwn(t, e) {
  switch (e.tagID) {
    case B.HTML:
      {
        Ec(t, e);
        break;
      }
    case B.HEAD:
      {
        t._insertElement(e, rt.HTML), t.headElement = t.openElements.current, t.insertionMode = be.IN_HEAD;
        break;
      }
    default:
      CO(t, e);
  }
}
function hwn(t, e) {
  let r = e.tagID;
  r === B.HEAD || r === B.BODY || r === B.HTML || r === B.BR ? CO(t, e) : t._err(e, je.endTagWithoutMatchingOpenElement);
}
function CO(t, e) {
  t._insertFakeElement(Be.HEAD, B.HEAD), t.headElement = t.openElements.current, t.insertionMode = be.IN_HEAD, t._processToken(e);
}
function Ip(t, e) {
  switch (e.tagID) {
    case B.HTML:
      {
        Ec(t, e);
        break;
      }
    case B.BASE:
    case B.BASEFONT:
    case B.BGSOUND:
    case B.LINK:
    case B.META:
      {
        t._appendElement(e, rt.HTML), e.ackSelfClosing = !0;
        break;
      }
    case B.TITLE:
      {
        t._switchToTextParsing(e, _c.RCDATA);
        break;
      }
    case B.NOSCRIPT:
      {
        t.options.scriptingEnabled ? t._switchToTextParsing(e, _c.RAWTEXT) : (t._insertElement(e, rt.HTML), t.insertionMode = be.IN_HEAD_NO_SCRIPT);
        break;
      }
    case B.NOFRAMES:
    case B.STYLE:
      {
        t._switchToTextParsing(e, _c.RAWTEXT);
        break;
      }
    case B.SCRIPT:
      {
        t._switchToTextParsing(e, _c.SCRIPT_DATA);
        break;
      }
    case B.TEMPLATE:
      {
        t._insertTemplate(e), t.activeFormattingElements.insertMarker(), t.framesetOk = !1, t.insertionMode = be.IN_TEMPLATE, t.tmplInsertionModeStack.unshift(be.IN_TEMPLATE);
        break;
      }
    case B.HEAD:
      {
        t._err(e, je.misplacedStartTagForHeadElement);
        break;
      }
    default:
      TO(t, e);
  }
}
function mwn(t, e) {
  switch (e.tagID) {
    case B.HEAD:
      {
        t.openElements.pop(), t.insertionMode = be.AFTER_HEAD;
        break;
      }
    case B.BODY:
    case B.BR:
    case B.HTML:
      {
        TO(t, e);
        break;
      }
    case B.TEMPLATE:
      {
        w3(t, e);
        break;
      }
    default:
      t._err(e, je.endTagWithoutMatchingOpenElement);
  }
}
function w3(t, e) {
  t.openElements.tmplCount > 0 ? (t.openElements.generateImpliedEndTagsThoroughly(), t.openElements.currentTagId !== B.TEMPLATE && t._err(e, je.closingOfElementWithOpenChildElements), t.openElements.popUntilTagNamePopped(B.TEMPLATE), t.activeFormattingElements.clearToLastMarker(), t.tmplInsertionModeStack.shift(), t._resetInsertionMode()) : t._err(e, je.endTagWithoutMatchingOpenElement);
}
function TO(t, e) {
  t.openElements.pop(), t.insertionMode = be.AFTER_HEAD, t._processToken(e);
}
function gwn(t, e) {
  switch (e.tagID) {
    case B.HTML:
      {
        Ec(t, e);
        break;
      }
    case B.BASEFONT:
    case B.BGSOUND:
    case B.HEAD:
    case B.LINK:
    case B.META:
    case B.NOFRAMES:
    case B.STYLE:
      {
        Ip(t, e);
        break;
      }
    case B.NOSCRIPT:
      {
        t._err(e, je.nestedNoscriptInHead);
        break;
      }
    default:
      RO(t, e);
  }
}
function ywn(t, e) {
  switch (e.tagID) {
    case B.NOSCRIPT:
      {
        t.openElements.pop(), t.insertionMode = be.IN_HEAD;
        break;
      }
    case B.BR:
      {
        RO(t, e);
        break;
      }
    default:
      t._err(e, je.endTagWithoutMatchingOpenElement);
  }
}
function RO(t, e) {
  let r = e.type === $n.EOF ? je.openElementsLeftAfterEof : je.disallowedContentInNoscriptInHead;
  t._err(e, r), t.openElements.pop(), t.insertionMode = be.IN_HEAD, t._processToken(e);
}
function bwn(t, e) {
  switch (e.tagID) {
    case B.HTML:
      {
        Ec(t, e);
        break;
      }
    case B.BODY:
      {
        t._insertElement(e, rt.HTML), t.framesetOk = !1, t.insertionMode = be.IN_BODY;
        break;
      }
    case B.FRAMESET:
      {
        t._insertElement(e, rt.HTML), t.insertionMode = be.IN_FRAMESET;
        break;
      }
    case B.BASE:
    case B.BASEFONT:
    case B.BGSOUND:
    case B.LINK:
    case B.META:
    case B.NOFRAMES:
    case B.SCRIPT:
    case B.STYLE:
    case B.TEMPLATE:
    case B.TITLE:
      {
        t._err(e, je.abandonedHeadElementChild), t.openElements.push(t.headElement, B.HEAD), Ip(t, e), t.openElements.remove(t.headElement);
        break;
      }
    case B.HEAD:
      {
        t._err(e, je.misplacedStartTagForHeadElement);
        break;
      }
    default:
      NO(t, e);
  }
}
function Awn(t, e) {
  switch (e.tagID) {
    case B.BODY:
    case B.HTML:
    case B.BR:
      {
        NO(t, e);
        break;
      }
    case B.TEMPLATE:
      {
        w3(t, e);
        break;
      }
    default:
      t._err(e, je.endTagWithoutMatchingOpenElement);
  }
}
function NO(t, e) {
  t._insertFakeElement(Be.BODY, B.BODY), t.insertionMode = be.IN_BODY, uW(t, e);
}
function uW(t, e) {
  switch (e.type) {
    case $n.CHARACTER:
      {
        $Dt(t, e);
        break;
      }
    case $n.WHITESPACE_CHARACTER:
      {
        UDt(t, e);
        break;
      }
    case $n.COMMENT:
      {
        YRe(t, e);
        break;
      }
    case $n.START_TAG:
      {
        Ec(t, e);
        break;
      }
    case $n.END_TAG:
      {
        xW(t, e);
        break;
      }
    case $n.EOF:
      {
        HDt(t, e);
        break;
      }
    default:
  }
}
function UDt(t, e) {
  t._reconstructActiveFormattingElements(), t._insertCharacters(e);
}
function $Dt(t, e) {
  t._reconstructActiveFormattingElements(), t._insertCharacters(e), t.framesetOk = !1;
}
function _wn(t, e) {
  t.openElements.tmplCount === 0 && t.treeAdapter.adoptAttributes(t.openElements.items[0], e.attrs);
}
function Ewn(t, e) {
  let r = t.openElements.tryPeekProperlyNestedBodyElement();
  r && t.openElements.tmplCount === 0 && (t.framesetOk = !1, t.treeAdapter.adoptAttributes(r, e.attrs));
}
function vwn(t, e) {
  let r = t.openElements.tryPeekProperlyNestedBodyElement();
  t.framesetOk && r && (t.treeAdapter.detachNode(r), t.openElements.popAllUpToHtmlElement(), t._insertElement(e, rt.HTML), t.insertionMode = be.IN_FRAMESET);
}
function Iwn(t, e) {
  t.openElements.hasInButtonScope(B.P) && t._closePElement(), t._insertElement(e, rt.HTML);
}
function Swn(t, e) {
  t.openElements.hasInButtonScope(B.P) && t._closePElement(), t.openElements.currentTagId !== void 0 && zS.has(t.openElements.currentTagId) && t.openElements.pop(), t._insertElement(e, rt.HTML);
}
function wwn(t, e) {
  t.openElements.hasInButtonScope(B.P) && t._closePElement(), t._insertElement(e, rt.HTML), t.skipNextNewLine = !0, t.framesetOk = !1;
}
function Cwn(t, e) {
  let r = t.openElements.tmplCount > 0;
  (!t.formElement || r) && (t.openElements.hasInButtonScope(B.P) && t._closePElement(), t._insertElement(e, rt.HTML), r || (t.formElement = t.openElements.current));
}
function Twn(t, e) {
  t.framesetOk = !1;
  let r = e.tagID;
  for (let n = t.openElements.stackTop; n >= 0; n--) {
    let i = t.openElements.tagIDs[n];
    if (r === B.LI && i === B.LI || (r === B.DD || r === B.DT) && (i === B.DD || i === B.DT)) {
      t.openElements.generateImpliedEndTagsWithExclusion(i), t.openElements.popUntilTagNamePopped(i);
      break;
    }
    if (i !== B.ADDRESS && i !== B.DIV && i !== B.P && t._isSpecialElement(t.openElements.items[n], i)) break;
  }
  t.openElements.hasInButtonScope(B.P) && t._closePElement(), t._insertElement(e, rt.HTML);
}
function Rwn(t, e) {
  t.openElements.hasInButtonScope(B.P) && t._closePElement(), t._insertElement(e, rt.HTML), t.tokenizer.state = _c.PLAINTEXT;
}
function Nwn(t, e) {
  t.openElements.hasInScope(B.BUTTON) && (t.openElements.generateImpliedEndTags(), t.openElements.popUntilTagNamePopped(B.BUTTON)), t._reconstructActiveFormattingElements(), t._insertElement(e, rt.HTML), t.framesetOk = !1;
}
function Dwn(t, e) {
  let r = t.activeFormattingElements.getElementEntryInScopeWithTagName(Be.A);
  r && (WRe(t, e), t.openElements.remove(r.element), t.activeFormattingElements.removeEntry(r)), t._reconstructActiveFormattingElements(), t._insertElement(e, rt.HTML), t.activeFormattingElements.pushElement(t.openElements.current, e);
}
function Pwn(t, e) {
  t._reconstructActiveFormattingElements(), t._insertElement(e, rt.HTML), t.activeFormattingElements.pushElement(t.openElements.current, e);
}
function Own(t, e) {
  t._reconstructActiveFormattingElements(), t.openElements.hasInScope(B.NOBR) && (WRe(t, e), t._reconstructActiveFormattingElements()), t._insertElement(e, rt.HTML), t.activeFormattingElements.pushElement(t.openElements.current, e);
}
function kwn(t, e) {
  t._reconstructActiveFormattingElements(), t._insertElement(e, rt.HTML), t.activeFormattingElements.insertMarker(), t.framesetOk = !1;
}
function Bwn(t, e) {
  t.treeAdapter.getDocumentMode(t.document) !== Ac.QUIRKS && t.openElements.hasInButtonScope(B.P) && t._closePElement(), t._insertElement(e, rt.HTML), t.framesetOk = !1, t.insertionMode = be.IN_TABLE;
}
function FDt(t, e) {
  t._reconstructActiveFormattingElements(), t._appendElement(e, rt.HTML), t.framesetOk = !1, e.ackSelfClosing = !0;
}
function qDt(t) {
  let e = JK(t, rm.TYPE);
  return e != null && e.toLowerCase() === ZSn;
}
function Mwn(t, e) {
  t._reconstructActiveFormattingElements(), t._appendElement(e, rt.HTML), qDt(e) || (t.framesetOk = !1), e.ackSelfClosing = !0;
}
function Lwn(t, e) {
  t._appendElement(e, rt.HTML), e.ackSelfClosing = !0;
}
function Uwn(t, e) {
  t.openElements.hasInButtonScope(B.P) && t._closePElement(), t._appendElement(e, rt.HTML), t.framesetOk = !1, e.ackSelfClosing = !0;
}
function $wn(t, e) {
  e.tagName = Be.IMG, e.tagID = B.IMG, FDt(t, e);
}
function Fwn(t, e) {
  t._insertElement(e, rt.HTML), t.skipNextNewLine = !0, t.tokenizer.state = _c.RCDATA, t.originalInsertionMode = t.insertionMode, t.framesetOk = !1, t.insertionMode = be.TEXT;
}
function qwn(t, e) {
  t.openElements.hasInButtonScope(B.P) && t._closePElement(), t._reconstructActiveFormattingElements(), t.framesetOk = !1, t._switchToTextParsing(e, _c.RAWTEXT);
}
function jwn(t, e) {
  t.framesetOk = !1, t._switchToTextParsing(e, _c.RAWTEXT);
}
function BDt(t, e) {
  t._switchToTextParsing(e, _c.RAWTEXT);
}
function Hwn(t, e) {
  t._reconstructActiveFormattingElements(), t._insertElement(e, rt.HTML), t.framesetOk = !1, t.insertionMode = t.insertionMode === be.IN_TABLE || t.insertionMode === be.IN_CAPTION || t.insertionMode === be.IN_TABLE_BODY || t.insertionMode === be.IN_ROW || t.insertionMode === be.IN_CELL ? be.IN_SELECT_IN_TABLE : be.IN_SELECT;
}
function Vwn(t, e) {
  t.openElements.currentTagId === B.OPTION && t.openElements.pop(), t._reconstructActiveFormattingElements(), t._insertElement(e, rt.HTML);
}
function Gwn(t, e) {
  t.openElements.hasInScope(B.RUBY) && t.openElements.generateImpliedEndTags(), t._insertElement(e, rt.HTML);
}
function Qwn(t, e) {
  t.openElements.hasInScope(B.RUBY) && t.openElements.generateImpliedEndTagsWithExclusion(B.RTC), t._insertElement(e, rt.HTML);
}
function zwn(t, e) {
  t._reconstructActiveFormattingElements(), GRe(e), sW(e), e.selfClosing ? t._appendElement(e, rt.MATHML) : t._insertElement(e, rt.MATHML), e.ackSelfClosing = !0;
}
function Ywn(t, e) {
  t._reconstructActiveFormattingElements(), QRe(e), sW(e), e.selfClosing ? t._appendElement(e, rt.SVG) : t._insertElement(e, rt.SVG), e.ackSelfClosing = !0;
}
function MDt(t, e) {
  t._reconstructActiveFormattingElements(), t._insertElement(e, rt.HTML);
}
function Ec(t, e) {
  switch (e.tagID) {
    case B.I:
    case B.S:
    case B.B:
    case B.U:
    case B.EM:
    case B.TT:
    case B.BIG:
    case B.CODE:
    case B.FONT:
    case B.SMALL:
    case B.STRIKE:
    case B.STRONG:
      {
        Pwn(t, e);
        break;
      }
    case B.A:
      {
        Dwn(t, e);
        break;
      }
    case B.H1:
    case B.H2:
    case B.H3:
    case B.H4:
    case B.H5:
    case B.H6:
      {
        Swn(t, e);
        break;
      }
    case B.P:
    case B.DL:
    case B.OL:
    case B.UL:
    case B.DIV:
    case B.DIR:
    case B.NAV:
    case B.MAIN:
    case B.MENU:
    case B.ASIDE:
    case B.CENTER:
    case B.FIGURE:
    case B.FOOTER:
    case B.HEADER:
    case B.HGROUP:
    case B.DIALOG:
    case B.DETAILS:
    case B.ADDRESS:
    case B.ARTICLE:
    case B.SEARCH:
    case B.SECTION:
    case B.SUMMARY:
    case B.FIELDSET:
    case B.BLOCKQUOTE:
    case B.FIGCAPTION:
      {
        Iwn(t, e);
        break;
      }
    case B.LI:
    case B.DD:
    case B.DT:
      {
        Twn(t, e);
        break;
      }
    case B.BR:
    case B.IMG:
    case B.WBR:
    case B.AREA:
    case B.EMBED:
    case B.KEYGEN:
      {
        FDt(t, e);
        break;
      }
    case B.HR:
      {
        Uwn(t, e);
        break;
      }
    case B.RB:
    case B.RTC:
      {
        Gwn(t, e);
        break;
      }
    case B.RT:
    case B.RP:
      {
        Qwn(t, e);
        break;
      }
    case B.PRE:
    case B.LISTING:
      {
        wwn(t, e);
        break;
      }
    case B.XMP:
      {
        qwn(t, e);
        break;
      }
    case B.SVG:
      {
        Ywn(t, e);
        break;
      }
    case B.HTML:
      {
        _wn(t, e);
        break;
      }
    case B.BASE:
    case B.LINK:
    case B.META:
    case B.STYLE:
    case B.TITLE:
    case B.SCRIPT:
    case B.BGSOUND:
    case B.BASEFONT:
    case B.TEMPLATE:
      {
        Ip(t, e);
        break;
      }
    case B.BODY:
      {
        Ewn(t, e);
        break;
      }
    case B.FORM:
      {
        Cwn(t, e);
        break;
      }
    case B.NOBR:
      {
        Own(t, e);
        break;
      }
    case B.MATH:
      {
        zwn(t, e);
        break;
      }
    case B.TABLE:
      {
        Bwn(t, e);
        break;
      }
    case B.INPUT:
      {
        Mwn(t, e);
        break;
      }
    case B.PARAM:
    case B.TRACK:
    case B.SOURCE:
      {
        Lwn(t, e);
        break;
      }
    case B.IMAGE:
      {
        $wn(t, e);
        break;
      }
    case B.BUTTON:
      {
        Nwn(t, e);
        break;
      }
    case B.APPLET:
    case B.OBJECT:
    case B.MARQUEE:
      {
        kwn(t, e);
        break;
      }
    case B.IFRAME:
      {
        jwn(t, e);
        break;
      }
    case B.SELECT:
      {
        Hwn(t, e);
        break;
      }
    case B.OPTION:
    case B.OPTGROUP:
      {
        Vwn(t, e);
        break;
      }
    case B.NOEMBED:
    case B.NOFRAMES:
      {
        BDt(t, e);
        break;
      }
    case B.FRAMESET:
      {
        vwn(t, e);
        break;
      }
    case B.TEXTAREA:
      {
        Fwn(t, e);
        break;
      }
    case B.NOSCRIPT:
      {
        t.options.scriptingEnabled ? BDt(t, e) : MDt(t, e);
        break;
      }
    case B.PLAINTEXT:
      {
        Rwn(t, e);
        break;
      }
    case B.COL:
    case B.TH:
    case B.TD:
    case B.TR:
    case B.HEAD:
    case B.FRAME:
    case B.TBODY:
    case B.TFOOT:
    case B.THEAD:
    case B.CAPTION:
    case B.COLGROUP:
      break;
    default:
      MDt(t, e);
  }
}
function Kwn(t, e) {
  if (t.openElements.hasInScope(B.BODY) && (t.insertionMode = be.AFTER_BODY, t.options.sourceCodeLocationInfo)) {
    let r = t.openElements.tryPeekProperlyNestedBodyElement();
    r && t._setEndLocation(r, e);
  }
}
function Wwn(t, e) {
  t.openElements.hasInScope(B.BODY) && (t.insertionMode = be.AFTER_BODY, JDt(t, e));
}
function Jwn(t, e) {
  let r = e.tagID;
  t.openElements.hasInScope(r) && (t.openElements.generateImpliedEndTags(), t.openElements.popUntilTagNamePopped(r));
}
function Xwn(t) {
  let e = t.openElements.tmplCount > 0,
    {
      formElement: r
    } = t;
  e || (t.formElement = null), (r || e) && t.openElements.hasInScope(B.FORM) && (t.openElements.generateImpliedEndTags(), e ? t.openElements.popUntilTagNamePopped(B.FORM) : r && t.openElements.remove(r));
}
function Zwn(t) {
  t.openElements.hasInButtonScope(B.P) || t._insertFakeElement(Be.P, B.P), t._closePElement();
}
function eCn(t) {
  t.openElements.hasInListItemScope(B.LI) && (t.openElements.generateImpliedEndTagsWithExclusion(B.LI), t.openElements.popUntilTagNamePopped(B.LI));
}
function tCn(t, e) {
  let r = e.tagID;
  t.openElements.hasInScope(r) && (t.openElements.generateImpliedEndTagsWithExclusion(r), t.openElements.popUntilTagNamePopped(r));
}
function rCn(t) {
  t.openElements.hasNumberedHeaderInScope() && (t.openElements.generateImpliedEndTags(), t.openElements.popUntilNumberedHeaderPopped());
}
function nCn(t, e) {
  let r = e.tagID;
  t.openElements.hasInScope(r) && (t.openElements.generateImpliedEndTags(), t.openElements.popUntilTagNamePopped(r), t.activeFormattingElements.clearToLastMarker());
}
function iCn(t) {
  t._reconstructActiveFormattingElements(), t._insertFakeElement(Be.BR, B.BR), t.openElements.pop(), t.framesetOk = !1;
}
function jDt(t, e) {
  let r = e.tagName,
    n = e.tagID;
  for (let i = t.openElements.stackTop; i > 0; i--) {
    let s = t.openElements.items[i],
      a = t.openElements.tagIDs[i];
    if (n === a && (n !== B.UNKNOWN || t.treeAdapter.getTagName(s) === r)) {
      t.openElements.generateImpliedEndTagsWithExclusion(n), t.openElements.stackTop >= i && t.openElements.shortenToLength(i);
      break;
    }
    if (t._isSpecialElement(s, a)) break;
  }
}
function xW(t, e) {
  switch (e.tagID) {
    case B.A:
    case B.B:
    case B.I:
    case B.S:
    case B.U:
    case B.EM:
    case B.TT:
    case B.BIG:
    case B.CODE:
    case B.FONT:
    case B.NOBR:
    case B.SMALL:
    case B.STRIKE:
    case B.STRONG:
      {
        WRe(t, e);
        break;
      }
    case B.P:
      {
        Zwn(t);
        break;
      }
    case B.DL:
    case B.UL:
    case B.OL:
    case B.DIR:
    case B.DIV:
    case B.NAV:
    case B.PRE:
    case B.MAIN:
    case B.MENU:
    case B.ASIDE:
    case B.BUTTON:
    case B.CENTER:
    case B.FIGURE:
    case B.FOOTER:
    case B.HEADER:
    case B.HGROUP:
    case B.DIALOG:
    case B.ADDRESS:
    case B.ARTICLE:
    case B.DETAILS:
    case B.SEARCH:
    case B.SECTION:
    case B.SUMMARY:
    case B.LISTING:
    case B.FIELDSET:
    case B.BLOCKQUOTE:
    case B.FIGCAPTION:
      {
        Jwn(t, e);
        break;
      }
    case B.LI:
      {
        eCn(t);
        break;
      }
    case B.DD:
    case B.DT:
      {
        tCn(t, e);
        break;
      }
    case B.H1:
    case B.H2:
    case B.H3:
    case B.H4:
    case B.H5:
    case B.H6:
      {
        rCn(t);
        break;
      }
    case B.BR:
      {
        iCn(t);
        break;
      }
    case B.BODY:
      {
        Kwn(t, e);
        break;
      }
    case B.HTML:
      {
        Wwn(t, e);
        break;
      }
    case B.FORM:
      {
        Xwn(t);
        break;
      }
    case B.APPLET:
    case B.OBJECT:
    case B.MARQUEE:
      {
        nCn(t, e);
        break;
      }
    case B.TEMPLATE:
      {
        w3(t, e);
        break;
      }
    default:
      jDt(t, e);
  }
}
function HDt(t, e) {
  t.tmplInsertionModeStack.length > 0 ? WDt(t, e) : JRe(t, e);
}
function sCn(t, e) {
  var r;
  e.tagID === B.SCRIPT && ((r = t.scriptHandler) === null || r === void 0 || r.call(t, t.openElements.current)), t.openElements.pop(), t.insertionMode = t.originalInsertionMode;
}
function aCn(t, e) {
  t._err(e, je.eofInElementThatCanContainOnlyText), t.openElements.pop(), t.insertionMode = t.originalInsertionMode, t.onEof(e);
}
function zRe(t, e) {
  if (t.openElements.currentTagId !== void 0 && LDt.has(t.openElements.currentTagId)) switch (t.pendingCharacterTokens.length = 0, t.hasNonWhitespacePendingCharacterToken = !1, t.originalInsertionMode = t.insertionMode, t.insertionMode = be.IN_TABLE_TEXT, e.type) {
    case $n.CHARACTER:
      {
        GDt(t, e);
        break;
      }
    case $n.WHITESPACE_CHARACTER:
      {
        VDt(t, e);
        break;
      }
  } else PO(t, e);
}
function oCn(t, e) {
  t.openElements.clearBackToTableContext(), t.activeFormattingElements.insertMarker(), t._insertElement(e, rt.HTML), t.insertionMode = be.IN_CAPTION;
}
function cCn(t, e) {
  t.openElements.clearBackToTableContext(), t._insertElement(e, rt.HTML), t.insertionMode = be.IN_COLUMN_GROUP;
}
function uCn(t, e) {
  t.openElements.clearBackToTableContext(), t._insertFakeElement(Be.COLGROUP, B.COLGROUP), t.insertionMode = be.IN_COLUMN_GROUP, XRe(t, e);
}
function xCn(t, e) {
  t.openElements.clearBackToTableContext(), t._insertElement(e, rt.HTML), t.insertionMode = be.IN_TABLE_BODY;
}
function lCn(t, e) {
  t.openElements.clearBackToTableContext(), t._insertFakeElement(Be.TBODY, B.TBODY), t.insertionMode = be.IN_TABLE_BODY, lW(t, e);
}
function dCn(t, e) {
  t.openElements.hasInTableScope(B.TABLE) && (t.openElements.popUntilTagNamePopped(B.TABLE), t._resetInsertionMode(), t._processStartTag(e));
}
function fCn(t, e) {
  qDt(e) ? t._appendElement(e, rt.HTML) : PO(t, e), e.ackSelfClosing = !0;
}
function pCn(t, e) {
  !t.formElement && t.openElements.tmplCount === 0 && (t._insertElement(e, rt.HTML), t.formElement = t.openElements.current, t.openElements.pop());
}
function KS(t, e) {
  switch (e.tagID) {
    case B.TD:
    case B.TH:
    case B.TR:
      {
        lCn(t, e);
        break;
      }
    case B.STYLE:
    case B.SCRIPT:
    case B.TEMPLATE:
      {
        Ip(t, e);
        break;
      }
    case B.COL:
      {
        uCn(t, e);
        break;
      }
    case B.FORM:
      {
        pCn(t, e);
        break;
      }
    case B.TABLE:
      {
        dCn(t, e);
        break;
      }
    case B.TBODY:
    case B.TFOOT:
    case B.THEAD:
      {
        xCn(t, e);
        break;
      }
    case B.INPUT:
      {
        fCn(t, e);
        break;
      }
    case B.CAPTION:
      {
        oCn(t, e);
        break;
      }
    case B.COLGROUP:
      {
        cCn(t, e);
        break;
      }
    default:
      PO(t, e);
  }
}
function DO(t, e) {
  switch (e.tagID) {
    case B.TABLE:
      {
        t.openElements.hasInTableScope(B.TABLE) && (t.openElements.popUntilTagNamePopped(B.TABLE), t._resetInsertionMode());
        break;
      }
    case B.TEMPLATE:
      {
        w3(t, e);
        break;
      }
    case B.BODY:
    case B.CAPTION:
    case B.COL:
    case B.COLGROUP:
    case B.HTML:
    case B.TBODY:
    case B.TD:
    case B.TFOOT:
    case B.TH:
    case B.THEAD:
    case B.TR:
      break;
    default:
      PO(t, e);
  }
}
function PO(t, e) {
  let r = t.fosterParentingEnabled;
  t.fosterParentingEnabled = !0, uW(t, e), t.fosterParentingEnabled = r;
}
function VDt(t, e) {
  t.pendingCharacterTokens.push(e);
}
function GDt(t, e) {
  t.pendingCharacterTokens.push(e), t.hasNonWhitespacePendingCharacterToken = !0;
}
function SO(t, e) {
  let r = 0;
  if (t.hasNonWhitespacePendingCharacterToken) for (; r < t.pendingCharacterTokens.length; r++) PO(t, t.pendingCharacterTokens[r]);else for (; r < t.pendingCharacterTokens.length; r++) t._insertCharacters(t.pendingCharacterTokens[r]);
  t.insertionMode = t.originalInsertionMode, t._processToken(e);
}
var QDt = new Set([B.CAPTION, B.COL, B.COLGROUP, B.TBODY, B.TD, B.TFOOT, B.TH, B.THEAD, B.TR]);
function hCn(t, e) {
  let r = e.tagID;
  QDt.has(r) ? t.openElements.hasInTableScope(B.CAPTION) && (t.openElements.generateImpliedEndTags(), t.openElements.popUntilTagNamePopped(B.CAPTION), t.activeFormattingElements.clearToLastMarker(), t.insertionMode = be.IN_TABLE, KS(t, e)) : Ec(t, e);
}
function mCn(t, e) {
  let r = e.tagID;
  switch (r) {
    case B.CAPTION:
    case B.TABLE:
      {
        t.openElements.hasInTableScope(B.CAPTION) && (t.openElements.generateImpliedEndTags(), t.openElements.popUntilTagNamePopped(B.CAPTION), t.activeFormattingElements.clearToLastMarker(), t.insertionMode = be.IN_TABLE, r === B.TABLE && DO(t, e));
        break;
      }
    case B.BODY:
    case B.COL:
    case B.COLGROUP:
    case B.HTML:
    case B.TBODY:
    case B.TD:
    case B.TFOOT:
    case B.TH:
    case B.THEAD:
    case B.TR:
      break;
    default:
      xW(t, e);
  }
}
function XRe(t, e) {
  switch (e.tagID) {
    case B.HTML:
      {
        Ec(t, e);
        break;
      }
    case B.COL:
      {
        t._appendElement(e, rt.HTML), e.ackSelfClosing = !0;
        break;
      }
    case B.TEMPLATE:
      {
        Ip(t, e);
        break;
      }
    default:
      oW(t, e);
  }
}
function gCn(t, e) {
  switch (e.tagID) {
    case B.COLGROUP:
      {
        t.openElements.currentTagId === B.COLGROUP && (t.openElements.pop(), t.insertionMode = be.IN_TABLE);
        break;
      }
    case B.TEMPLATE:
      {
        w3(t, e);
        break;
      }
    case B.COL:
      break;
    default:
      oW(t, e);
  }
}
function oW(t, e) {
  t.openElements.currentTagId === B.COLGROUP && (t.openElements.pop(), t.insertionMode = be.IN_TABLE, t._processToken(e));
}
function lW(t, e) {
  switch (e.tagID) {
    case B.TR:
      {
        t.openElements.clearBackToTableBodyContext(), t._insertElement(e, rt.HTML), t.insertionMode = be.IN_ROW;
        break;
      }
    case B.TH:
    case B.TD:
      {
        t.openElements.clearBackToTableBodyContext(), t._insertFakeElement(Be.TR, B.TR), t.insertionMode = be.IN_ROW, dW(t, e);
        break;
      }
    case B.CAPTION:
    case B.COL:
    case B.COLGROUP:
    case B.TBODY:
    case B.TFOOT:
    case B.THEAD:
      {
        t.openElements.hasTableBodyContextInTableScope() && (t.openElements.clearBackToTableBodyContext(), t.openElements.pop(), t.insertionMode = be.IN_TABLE, KS(t, e));
        break;
      }
    default:
      KS(t, e);
  }
}
function KRe(t, e) {
  let r = e.tagID;
  switch (e.tagID) {
    case B.TBODY:
    case B.TFOOT:
    case B.THEAD:
      {
        t.openElements.hasInTableScope(r) && (t.openElements.clearBackToTableBodyContext(), t.openElements.pop(), t.insertionMode = be.IN_TABLE);
        break;
      }
    case B.TABLE:
      {
        t.openElements.hasTableBodyContextInTableScope() && (t.openElements.clearBackToTableBodyContext(), t.openElements.pop(), t.insertionMode = be.IN_TABLE, DO(t, e));
        break;
      }
    case B.BODY:
    case B.CAPTION:
    case B.COL:
    case B.COLGROUP:
    case B.HTML:
    case B.TD:
    case B.TH:
    case B.TR:
      break;
    default:
      DO(t, e);
  }
}
function dW(t, e) {
  switch (e.tagID) {
    case B.TH:
    case B.TD:
      {
        t.openElements.clearBackToTableRowContext(), t._insertElement(e, rt.HTML), t.insertionMode = be.IN_CELL, t.activeFormattingElements.insertMarker();
        break;
      }
    case B.CAPTION:
    case B.COL:
    case B.COLGROUP:
    case B.TBODY:
    case B.TFOOT:
    case B.THEAD:
    case B.TR:
      {
        t.openElements.hasInTableScope(B.TR) && (t.openElements.clearBackToTableRowContext(), t.openElements.pop(), t.insertionMode = be.IN_TABLE_BODY, lW(t, e));
        break;
      }
    default:
      KS(t, e);
  }
}
function zDt(t, e) {
  switch (e.tagID) {
    case B.TR:
      {
        t.openElements.hasInTableScope(B.TR) && (t.openElements.clearBackToTableRowContext(), t.openElements.pop(), t.insertionMode = be.IN_TABLE_BODY);
        break;
      }
    case B.TABLE:
      {
        t.openElements.hasInTableScope(B.TR) && (t.openElements.clearBackToTableRowContext(), t.openElements.pop(), t.insertionMode = be.IN_TABLE_BODY, KRe(t, e));
        break;
      }
    case B.TBODY:
    case B.TFOOT:
    case B.THEAD:
      {
        (t.openElements.hasInTableScope(e.tagID) || t.openElements.hasInTableScope(B.TR)) && (t.openElements.clearBackToTableRowContext(), t.openElements.pop(), t.insertionMode = be.IN_TABLE_BODY, KRe(t, e));
        break;
      }
    case B.BODY:
    case B.CAPTION:
    case B.COL:
    case B.COLGROUP:
    case B.HTML:
    case B.TD:
    case B.TH:
      break;
    default:
      DO(t, e);
  }
}
function yCn(t, e) {
  let r = e.tagID;
  QDt.has(r) ? (t.openElements.hasInTableScope(B.TD) || t.openElements.hasInTableScope(B.TH)) && (t._closeTableCell(), dW(t, e)) : Ec(t, e);
}
function bCn(t, e) {
  let r = e.tagID;
  switch (r) {
    case B.TD:
    case B.TH:
      {
        t.openElements.hasInTableScope(r) && (t.openElements.generateImpliedEndTags(), t.openElements.popUntilTagNamePopped(r), t.activeFormattingElements.clearToLastMarker(), t.insertionMode = be.IN_ROW);
        break;
      }
    case B.TABLE:
    case B.TBODY:
    case B.TFOOT:
    case B.THEAD:
    case B.TR:
      {
        t.openElements.hasInTableScope(r) && (t._closeTableCell(), zDt(t, e));
        break;
      }
    case B.BODY:
    case B.CAPTION:
    case B.COL:
    case B.COLGROUP:
    case B.HTML:
      break;
    default:
      xW(t, e);
  }
}
function YDt(t, e) {
  switch (e.tagID) {
    case B.HTML:
      {
        Ec(t, e);
        break;
      }
    case B.OPTION:
      {
        t.openElements.currentTagId === B.OPTION && t.openElements.pop(), t._insertElement(e, rt.HTML);
        break;
      }
    case B.OPTGROUP:
      {
        t.openElements.currentTagId === B.OPTION && t.openElements.pop(), t.openElements.currentTagId === B.OPTGROUP && t.openElements.pop(), t._insertElement(e, rt.HTML);
        break;
      }
    case B.HR:
      {
        t.openElements.currentTagId === B.OPTION && t.openElements.pop(), t.openElements.currentTagId === B.OPTGROUP && t.openElements.pop(), t._appendElement(e, rt.HTML), e.ackSelfClosing = !0;
        break;
      }
    case B.INPUT:
    case B.KEYGEN:
    case B.TEXTAREA:
    case B.SELECT:
      {
        t.openElements.hasInSelectScope(B.SELECT) && (t.openElements.popUntilTagNamePopped(B.SELECT), t._resetInsertionMode(), e.tagID !== B.SELECT && t._processStartTag(e));
        break;
      }
    case B.SCRIPT:
    case B.TEMPLATE:
      {
        Ip(t, e);
        break;
      }
    default:
  }
}
function KDt(t, e) {
  switch (e.tagID) {
    case B.OPTGROUP:
      {
        t.openElements.stackTop > 0 && t.openElements.currentTagId === B.OPTION && t.openElements.tagIDs[t.openElements.stackTop - 1] === B.OPTGROUP && t.openElements.pop(), t.openElements.currentTagId === B.OPTGROUP && t.openElements.pop();
        break;
      }
    case B.OPTION:
      {
        t.openElements.currentTagId === B.OPTION && t.openElements.pop();
        break;
      }
    case B.SELECT:
      {
        t.openElements.hasInSelectScope(B.SELECT) && (t.openElements.popUntilTagNamePopped(B.SELECT), t._resetInsertionMode());
        break;
      }
    case B.TEMPLATE:
      {
        w3(t, e);
        break;
      }
    default:
  }
}
function ACn(t, e) {
  let r = e.tagID;
  r === B.CAPTION || r === B.TABLE || r === B.TBODY || r === B.TFOOT || r === B.THEAD || r === B.TR || r === B.TD || r === B.TH ? (t.openElements.popUntilTagNamePopped(B.SELECT), t._resetInsertionMode(), t._processStartTag(e)) : YDt(t, e);
}
function _Cn(t, e) {
  let r = e.tagID;
  r === B.CAPTION || r === B.TABLE || r === B.TBODY || r === B.TFOOT || r === B.THEAD || r === B.TR || r === B.TD || r === B.TH ? t.openElements.hasInTableScope(r) && (t.openElements.popUntilTagNamePopped(B.SELECT), t._resetInsertionMode(), t.onEndTag(e)) : KDt(t, e);
}
function ECn(t, e) {
  switch (e.tagID) {
    case B.BASE:
    case B.BASEFONT:
    case B.BGSOUND:
    case B.LINK:
    case B.META:
    case B.NOFRAMES:
    case B.SCRIPT:
    case B.STYLE:
    case B.TEMPLATE:
    case B.TITLE:
      {
        Ip(t, e);
        break;
      }
    case B.CAPTION:
    case B.COLGROUP:
    case B.TBODY:
    case B.TFOOT:
    case B.THEAD:
      {
        t.tmplInsertionModeStack[0] = be.IN_TABLE, t.insertionMode = be.IN_TABLE, KS(t, e);
        break;
      }
    case B.COL:
      {
        t.tmplInsertionModeStack[0] = be.IN_COLUMN_GROUP, t.insertionMode = be.IN_COLUMN_GROUP, XRe(t, e);
        break;
      }
    case B.TR:
      {
        t.tmplInsertionModeStack[0] = be.IN_TABLE_BODY, t.insertionMode = be.IN_TABLE_BODY, lW(t, e);
        break;
      }
    case B.TD:
    case B.TH:
      {
        t.tmplInsertionModeStack[0] = be.IN_ROW, t.insertionMode = be.IN_ROW, dW(t, e);
        break;
      }
    default:
      t.tmplInsertionModeStack[0] = be.IN_BODY, t.insertionMode = be.IN_BODY, Ec(t, e);
  }
}
function vCn(t, e) {
  e.tagID === B.TEMPLATE && w3(t, e);
}
function WDt(t, e) {
  t.openElements.tmplCount > 0 ? (t.openElements.popUntilTagNamePopped(B.TEMPLATE), t.activeFormattingElements.clearToLastMarker(), t.tmplInsertionModeStack.shift(), t._resetInsertionMode(), t.onEof(e)) : JRe(t, e);
}
function ICn(t, e) {
  e.tagID === B.HTML ? Ec(t, e) : cW(t, e);
}
function JDt(t, e) {
  var r;
  if (e.tagID === B.HTML) {
    if (t.fragmentContext || (t.insertionMode = be.AFTER_AFTER_BODY), t.options.sourceCodeLocationInfo && t.openElements.tagIDs[0] === B.HTML) {
      t._setEndLocation(t.openElements.items[0], e);
      let n = t.openElements.items[1];
      n && !(!((r = t.treeAdapter.getNodeSourceCodeLocation(n)) === null || r === void 0) && r.endTag) && t._setEndLocation(n, e);
    }
  } else cW(t, e);
}
function cW(t, e) {
  t.insertionMode = be.IN_BODY, uW(t, e);
}
function SCn(t, e) {
  switch (e.tagID) {
    case B.HTML:
      {
        Ec(t, e);
        break;
      }
    case B.FRAMESET:
      {
        t._insertElement(e, rt.HTML);
        break;
      }
    case B.FRAME:
      {
        t._appendElement(e, rt.HTML), e.ackSelfClosing = !0;
        break;
      }
    case B.NOFRAMES:
      {
        Ip(t, e);
        break;
      }
    default:
  }
}
function wCn(t, e) {
  e.tagID === B.FRAMESET && !t.openElements.isRootHtmlElementCurrent() && (t.openElements.pop(), !t.fragmentContext && t.openElements.currentTagId !== B.FRAMESET && (t.insertionMode = be.AFTER_FRAMESET));
}
function CCn(t, e) {
  switch (e.tagID) {
    case B.HTML:
      {
        Ec(t, e);
        break;
      }
    case B.NOFRAMES:
      {
        Ip(t, e);
        break;
      }
    default:
  }
}
function TCn(t, e) {
  e.tagID === B.HTML && (t.insertionMode = be.AFTER_AFTER_FRAMESET);
}
function RCn(t, e) {
  e.tagID === B.HTML ? Ec(t, e) : aW(t, e);
}
function aW(t, e) {
  t.insertionMode = be.IN_BODY, uW(t, e);
}
function NCn(t, e) {
  switch (e.tagID) {
    case B.HTML:
      {
        Ec(t, e);
        break;
      }
    case B.NOFRAMES:
      {
        Ip(t, e);
        break;
      }
    default:
  }
}
function DCn(t, e) {
  e.chars = gs, t._insertCharacters(e);
}
function PCn(t, e) {
  t._insertCharacters(e), t.framesetOk = !1;
}
function XDt(t) {
  for (; t.treeAdapter.getNamespaceURI(t.openElements.current) !== rt.HTML && t.openElements.currentTagId !== void 0 && !t._isIntegrationPoint(t.openElements.currentTagId, t.openElements.current);) t.openElements.pop();
}
function OCn(t, e) {
  if (NDt(e)) XDt(t), t._startTagOutsideForeignContent(e);else {
    let r = t._getAdjustedCurrentElement(),
      n = t.treeAdapter.getNamespaceURI(r);
    n === rt.MATHML ? GRe(e) : n === rt.SVG && (DDt(e), QRe(e)), sW(e), e.selfClosing ? t._appendElement(e, n) : t._insertElement(e, n), e.ackSelfClosing = !0;
  }
}
function kCn(t, e) {
  if (e.tagID === B.P || e.tagID === B.BR) {
    XDt(t), t._endTagOutsideForeignContent(e);
    return;
  }
  for (let r = t.openElements.stackTop; r > 0; r--) {
    let n = t.openElements.items[r];
    if (t.treeAdapter.getNamespaceURI(n) === rt.HTML) {
      t._endTagOutsideForeignContent(e);
      break;
    }
    let i = t.treeAdapter.getTagName(n);
    if (i.toLowerCase() === e.tagName) {
      e.tagName = i, t.openElements.shortenToLength(r);
      break;
    }
  }
}
function ZDt(t, e) {
  return function (n) {
    let i,
      s = 0,
      a = "";
    for (; i = t.exec(n);) s !== i.index && (a += n.substring(s, i.index)), a += e.get(i[0].charCodeAt(0)), s = i.index + 1;
    return a + n.substring(s);
  };
}
var ePt = ZDt(/["&\u00A0]/g, new Map([[34, "&quot;"], [38, "&amp;"], [160, "&nbsp;"]]));
var tPt = ZDt(/[&<>\u00A0]/g, new Map([[38, "&amp;"], [60, "&lt;"], [62, "&gt;"], [160, "&nbsp;"]]));
var BCn = new Set([Be.AREA, Be.BASE, Be.BASEFONT, Be.BGSOUND, Be.BR, Be.COL, Be.EMBED, Be.FRAME, Be.HR, Be.IMG, Be.INPUT, Be.KEYGEN, Be.LINK, Be.META, Be.PARAM, Be.SOURCE, Be.TRACK, Be.WBR]);
function MCn(t, e) {
  return e.treeAdapter.isElementNode(t) && e.treeAdapter.getNamespaceURI(t) === rt.HTML && BCn.has(e.treeAdapter.getTagName(t));
}
var LCn = {
  treeAdapter: Yd,
  scriptingEnabled: !0
};
function ZRe(t, e) {
  let r = {
    ...LCn,
    ...e
  };
  return rPt(t, r);
}
function UCn(t, e) {
  let r = "",
    n = e.treeAdapter.isElementNode(t) && e.treeAdapter.getTagName(t) === Be.TEMPLATE && e.treeAdapter.getNamespaceURI(t) === rt.HTML ? e.treeAdapter.getTemplateContent(t) : t,
    i = e.treeAdapter.getChildNodes(n);
  if (i) for (let s of i) r += rPt(s, e);
  return r;
}
function rPt(t, e) {
  return e.treeAdapter.isElementNode(t) ? $Cn(t, e) : e.treeAdapter.isTextNode(t) ? qCn(t, e) : e.treeAdapter.isCommentNode(t) ? jCn(t, e) : e.treeAdapter.isDocumentTypeNode(t) ? HCn(t, e) : "";
}
function $Cn(t, e) {
  let r = e.treeAdapter.getTagName(t);
  return `<${r}${FCn(t, e)}>${MCn(t, e) ? "" : `${UCn(t, e)}</${r}>`}`;
}
function FCn(t, {
  treeAdapter: e
}) {
  let r = "";
  for (let n of e.getAttrList(t)) {
    if (r += " ", n.namespace) switch (n.namespace) {
      case rt.XML:
        {
          r += `xml:${n.name}`;
          break;
        }
      case rt.XMLNS:
        {
          n.name !== "xmlns" && (r += "xmlns:"), r += n.name;
          break;
        }
      case rt.XLINK:
        {
          r += `xlink:${n.name}`;
          break;
        }
      default:
        r += `${n.prefix}:${n.name}`;
    } else r += n.name;
    r += `="${ePt(n.value)}"`;
  }
  return r;
}
function qCn(t, e) {
  let {
      treeAdapter: r
    } = e,
    n = r.getTextNodeContent(t),
    i = r.getParentNode(t),
    s = i && r.isElementNode(i) && r.getTagName(i);
  return s && r.getNamespaceURI(i) === rt.HTML && VRe(s, e.scriptingEnabled) ? n : tPt(n);
}
function jCn(t, {
  treeAdapter: e
}) {
  return `<!--${e.getCommentNodeContent(t)}-->`;
}
function HCn(t, {
  treeAdapter: e
}) {
  return `<!DOCTYPE ${e.getDocumentTypeNodeName(t)}>`;
}
function nPt(t, e) {
  return YS.parse(t, e);
}
function iPt(t, e, r) {
  typeof t == "string" && (r = e, e = t, t = null);
  let n = YS.getFragmentParser(t, r);
  return n.tokenizer.write(e, !0), n.getFragment();
}
function sPt(t) {
  let e = t.includes("\"") ? "'" : "\"";
  return e + t + e;
}
function VCn(t, e, r) {
  let n = "!DOCTYPE ";
  return t && (n += t), e ? n += ` PUBLIC ${sPt(e)}` : r && (n += " SYSTEM"), r && (n += ` ${sPt(r)}`), n;
}
var Lg = {
  isCommentNode: E3,
  isElementNode: jt,
  isTextNode: hx,
  createDocument() {
    let t = new hl([]);
    return t["x-mode"] = eW.DOCUMENT_MODE.NO_QUIRKS, t;
  },
  createDocumentFragment() {
    return new hl([]);
  },
  createElement(t, e, r) {
    let n = Object.create(null),
      i = Object.create(null),
      s = Object.create(null);
    for (let o = 0; o < r.length; o++) {
      let c = r[o].name;
      n[c] = r[o].value, i[c] = r[o].namespace, s[c] = r[o].prefix;
    }
    let a = new _3(t, n, []);
    return a.namespace = e, a["x-attribsNamespace"] = i, a["x-attribsPrefix"] = s, a;
  },
  createCommentNode(t) {
    return new b3(t);
  },
  createTextNode(t) {
    return new Zh(t);
  },
  appendChild(t, e) {
    let r = t.children[t.children.length - 1];
    r && (r.next = e, e.prev = r), t.children.push(e), e.parent = t;
  },
  insertBefore(t, e, r) {
    let n = t.children.indexOf(r),
      {
        prev: i
      } = r;
    i && (i.next = e, e.prev = i), r.prev = e, e.next = r, t.children.splice(n, 0, e), e.parent = t;
  },
  setTemplateContent(t, e) {
    Lg.appendChild(t, e);
  },
  getTemplateContent(t) {
    return t.children[0];
  },
  setDocumentType(t, e, r, n) {
    let i = VCn(e, r, n),
      s = t.children.find(a => gK(a) && a.name === "!doctype");
    s ? s.data = i ?? null : (s = new A3("!doctype", i), Lg.appendChild(t, s)), s["x-name"] = e, s["x-publicId"] = r, s["x-systemId"] = n;
  },
  setDocumentMode(t, e) {
    t["x-mode"] = e;
  },
  getDocumentMode(t) {
    return t["x-mode"];
  },
  detachNode(t) {
    if (t.parent) {
      let e = t.parent.children.indexOf(t),
        {
          prev: r,
          next: n
        } = t;
      t.prev = null, t.next = null, r && (r.next = n), n && (n.prev = r), t.parent.children.splice(e, 1), t.parent = null;
    }
  },
  insertText(t, e) {
    let r = t.children[t.children.length - 1];
    r && hx(r) ? r.data += e : Lg.appendChild(t, Lg.createTextNode(e));
  },
  insertTextBefore(t, e, r) {
    let n = t.children[t.children.indexOf(r) - 1];
    n && hx(n) ? n.data += e : Lg.insertBefore(t, Lg.createTextNode(e), r);
  },
  adoptAttributes(t, e) {
    for (let r = 0; r < e.length; r++) {
      let n = e[r].name;
      t.attribs[n] === void 0 && (t.attribs[n] = e[r].value, t["x-attribsNamespace"][n] = e[r].namespace, t["x-attribsPrefix"][n] = e[r].prefix);
    }
  },
  getFirstChild(t) {
    return t.children[0];
  },
  getChildNodes(t) {
    return t.children;
  },
  getParentNode(t) {
    return t.parent;
  },
  getAttrList(t) {
    return t.attributes;
  },
  getTagName(t) {
    return t.name;
  },
  getNamespaceURI(t) {
    return t.namespace;
  },
  getTextNodeContent(t) {
    return t.data;
  },
  getCommentNodeContent(t) {
    return t.data;
  },
  getDocumentTypeNodeName(t) {
    var e;
    return (e = t["x-name"]) !== null && e !== void 0 ? e : "";
  },
  getDocumentTypeNodePublicId(t) {
    var e;
    return (e = t["x-publicId"]) !== null && e !== void 0 ? e : "";
  },
  getDocumentTypeNodeSystemId(t) {
    var e;
    return (e = t["x-systemId"]) !== null && e !== void 0 ? e : "";
  },
  isDocumentTypeNode(t) {
    return gK(t) && t.name === "!doctype";
  },
  setNodeSourceCodeLocation(t, e) {
    e && (t.startIndex = e.startOffset, t.endIndex = e.endOffset), t.sourceCodeLocation = e;
  },
  getNodeSourceCodeLocation(t) {
    return t.sourceCodeLocation;
  },
  updateNodeSourceCodeLocation(t, e) {
    e.endOffset != null && (t.endIndex = e.endOffset), t.sourceCodeLocation = {
      ...t.sourceCodeLocation,
      ...e
    };
  }
};
function aPt(t, e, r, n) {
  let i = {
    scriptingEnabled: typeof e.scriptingEnabled == "boolean" ? e.scriptingEnabled : !0,
    treeAdapter: Lg,
    sourceCodeLocationInfo: e.sourceCodeLocationInfo
  };
  return r ? nPt(t, i) : iPt(n, t, i);
}
var GCn = {
  treeAdapter: Lg
};
function oPt(t) {
  let e = "length" in t ? t : [t];
  for (let n = 0; n < e.length; n += 1) {
    let i = e[n];
    _p(i) && Array.prototype.splice.call(e, n, 1, ...i.children);
  }
  let r = "";
  for (let n = 0; n < e.length; n += 1) {
    let i = e[n];
    r += ZRe(i, GCn);
  }
  return r;
}
var Dt;
(function (t) {
  t[t.Tab = 9] = "Tab", t[t.NewLine = 10] = "NewLine", t[t.FormFeed = 12] = "FormFeed", t[t.CarriageReturn = 13] = "CarriageReturn", t[t.Space = 32] = "Space", t[t.ExclamationMark = 33] = "ExclamationMark", t[t.Number = 35] = "Number", t[t.Amp = 38] = "Amp", t[t.SingleQuote = 39] = "SingleQuote", t[t.DoubleQuote = 34] = "DoubleQuote", t[t.Dash = 45] = "Dash", t[t.Slash = 47] = "Slash", t[t.Zero = 48] = "Zero", t[t.Nine = 57] = "Nine", t[t.Semi = 59] = "Semi", t[t.Lt = 60] = "Lt", t[t.Eq = 61] = "Eq", t[t.Gt = 62] = "Gt", t[t.Questionmark = 63] = "Questionmark", t[t.UpperA = 65] = "UpperA", t[t.LowerA = 97] = "LowerA", t[t.UpperF = 70] = "UpperF", t[t.LowerF = 102] = "LowerF", t[t.UpperZ = 90] = "UpperZ", t[t.LowerZ = 122] = "LowerZ", t[t.LowerX = 120] = "LowerX", t[t.OpeningSquareBracket = 91] = "OpeningSquareBracket";
})(Dt || (Dt = {}));
var nt;
(function (t) {
  t[t.Text = 1] = "Text", t[t.BeforeTagName = 2] = "BeforeTagName", t[t.InTagName = 3] = "InTagName", t[t.InSelfClosingTag = 4] = "InSelfClosingTag", t[t.BeforeClosingTagName = 5] = "BeforeClosingTagName", t[t.InClosingTagName = 6] = "InClosingTagName", t[t.AfterClosingTagName = 7] = "AfterClosingTagName", t[t.BeforeAttributeName = 8] = "BeforeAttributeName", t[t.InAttributeName = 9] = "InAttributeName", t[t.AfterAttributeName = 10] = "AfterAttributeName", t[t.BeforeAttributeValue = 11] = "BeforeAttributeValue", t[t.InAttributeValueDq = 12] = "InAttributeValueDq", t[t.InAttributeValueSq = 13] = "InAttributeValueSq", t[t.InAttributeValueNq = 14] = "InAttributeValueNq", t[t.BeforeDeclaration = 15] = "BeforeDeclaration", t[t.InDeclaration = 16] = "InDeclaration", t[t.InProcessingInstruction = 17] = "InProcessingInstruction", t[t.BeforeComment = 18] = "BeforeComment", t[t.CDATASequence = 19] = "CDATASequence", t[t.InSpecialComment = 20] = "InSpecialComment", t[t.InCommentLike = 21] = "InCommentLike", t[t.BeforeSpecialS = 22] = "BeforeSpecialS", t[t.SpecialStartSequence = 23] = "SpecialStartSequence", t[t.InSpecialTag = 24] = "InSpecialTag", t[t.BeforeEntity = 25] = "BeforeEntity", t[t.BeforeNumericEntity = 26] = "BeforeNumericEntity", t[t.InNamedEntity = 27] = "InNamedEntity", t[t.InNumericEntity = 28] = "InNumericEntity", t[t.InHexEntity = 29] = "InHexEntity";
})(nt || (nt = {}));
function Ug(t) {
  return t === Dt.Space || t === Dt.NewLine || t === Dt.Tab || t === Dt.FormFeed || t === Dt.CarriageReturn;
}
function fW(t) {
  return t === Dt.Slash || t === Dt.Gt || Ug(t);
}
function cPt(t) {
  return t >= Dt.Zero && t <= Dt.Nine;
}
function QCn(t) {
  return t >= Dt.LowerA && t <= Dt.LowerZ || t >= Dt.UpperA && t <= Dt.UpperZ;
}
function zCn(t) {
  return t >= Dt.UpperA && t <= Dt.UpperF || t >= Dt.LowerA && t <= Dt.LowerF;
}
var Sp;
(function (t) {
  t[t.NoValue = 0] = "NoValue", t[t.Unquoted = 1] = "Unquoted", t[t.Single = 2] = "Single", t[t.Double = 3] = "Double";
})(Sp || (Sp = {}));
var bx = {
  Cdata: new Uint8Array([67, 68, 65, 84, 65, 91]),
  CdataEnd: new Uint8Array([93, 93, 62]),
  CommentEnd: new Uint8Array([45, 45, 62]),
  ScriptEnd: new Uint8Array([60, 47, 115, 99, 114, 105, 112, 116]),
  StyleEnd: new Uint8Array([60, 47, 115, 116, 121, 108, 101]),
  TitleEnd: new Uint8Array([60, 47, 116, 105, 116, 108, 101])
};
var WS = class {
  constructor({
    xmlMode: e = !1,
    decodeEntities: r = !0
  }, n) {
    this.cbs = n, this.state = nt.Text, this.buffer = "", this.sectionStart = 0, this.index = 0, this.baseState = nt.Text, this.isSpecial = !1, this.running = !0, this.offset = 0, this.currentSequence = void 0, this.sequenceIndex = 0, this.trieIndex = 0, this.trieCurrent = 0, this.entityResult = 0, this.entityExcess = 0, this.xmlMode = e, this.decodeEntities = r, this.entityTrie = e ? bK : yK;
  }
  reset() {
    this.state = nt.Text, this.buffer = "", this.sectionStart = 0, this.index = 0, this.baseState = nt.Text, this.currentSequence = void 0, this.running = !0, this.offset = 0;
  }
  write(e) {
    this.offset += this.buffer.length, this.buffer = e, this.parse();
  }
  end() {
    this.running && this.finish();
  }
  pause() {
    this.running = !1;
  }
  resume() {
    this.running = !0, this.index < this.buffer.length + this.offset && this.parse();
  }
  getIndex() {
    return this.index;
  }
  getSectionStart() {
    return this.sectionStart;
  }
  stateText(e) {
    e === Dt.Lt || !this.decodeEntities && this.fastForwardTo(Dt.Lt) ? (this.index > this.sectionStart && this.cbs.ontext(this.sectionStart, this.index), this.state = nt.BeforeTagName, this.sectionStart = this.index) : this.decodeEntities && e === Dt.Amp && (this.state = nt.BeforeEntity);
  }
  stateSpecialStartSequence(e) {
    let r = this.sequenceIndex === this.currentSequence.length;
    if (!(r ? fW(e) : (e | 32) === this.currentSequence[this.sequenceIndex])) this.isSpecial = !1;else if (!r) {
      this.sequenceIndex++;
      return;
    }
    this.sequenceIndex = 0, this.state = nt.InTagName, this.stateInTagName(e);
  }
  stateInSpecialTag(e) {
    if (this.sequenceIndex === this.currentSequence.length) {
      if (e === Dt.Gt || Ug(e)) {
        let r = this.index - this.currentSequence.length;
        if (this.sectionStart < r) {
          let n = this.index;
          this.index = r, this.cbs.ontext(this.sectionStart, r), this.index = n;
        }
        this.isSpecial = !1, this.sectionStart = r + 2, this.stateInClosingTagName(e);
        return;
      }
      this.sequenceIndex = 0;
    }
    (e | 32) === this.currentSequence[this.sequenceIndex] ? this.sequenceIndex += 1 : this.sequenceIndex === 0 ? this.currentSequence === bx.TitleEnd ? this.decodeEntities && e === Dt.Amp && (this.state = nt.BeforeEntity) : this.fastForwardTo(Dt.Lt) && (this.sequenceIndex = 1) : this.sequenceIndex = +(e === Dt.Lt);
  }
  stateCDATASequence(e) {
    e === bx.Cdata[this.sequenceIndex] ? ++this.sequenceIndex === bx.Cdata.length && (this.state = nt.InCommentLike, this.currentSequence = bx.CdataEnd, this.sequenceIndex = 0, this.sectionStart = this.index + 1) : (this.sequenceIndex = 0, this.state = nt.InDeclaration, this.stateInDeclaration(e));
  }
  fastForwardTo(e) {
    for (; ++this.index < this.buffer.length + this.offset;) if (this.buffer.charCodeAt(this.index - this.offset) === e) return !0;
    return this.index = this.buffer.length + this.offset - 1, !1;
  }
  stateInCommentLike(e) {
    e === this.currentSequence[this.sequenceIndex] ? ++this.sequenceIndex === this.currentSequence.length && (this.currentSequence === bx.CdataEnd ? this.cbs.oncdata(this.sectionStart, this.index, 2) : this.cbs.oncomment(this.sectionStart, this.index, 2), this.sequenceIndex = 0, this.sectionStart = this.index + 1, this.state = nt.Text) : this.sequenceIndex === 0 ? this.fastForwardTo(this.currentSequence[0]) && (this.sequenceIndex = 1) : e !== this.currentSequence[this.sequenceIndex - 1] && (this.sequenceIndex = 0);
  }
  isTagStartChar(e) {
    return this.xmlMode ? !fW(e) : QCn(e);
  }
  startSpecial(e, r) {
    this.isSpecial = !0, this.currentSequence = e, this.sequenceIndex = r, this.state = nt.SpecialStartSequence;
  }
  stateBeforeTagName(e) {
    if (e === Dt.ExclamationMark) this.state = nt.BeforeDeclaration, this.sectionStart = this.index + 1;else if (e === Dt.Questionmark) this.state = nt.InProcessingInstruction, this.sectionStart = this.index + 1;else if (this.isTagStartChar(e)) {
      let r = e | 32;
      this.sectionStart = this.index, !this.xmlMode && r === bx.TitleEnd[2] ? this.startSpecial(bx.TitleEnd, 3) : this.state = !this.xmlMode && r === bx.ScriptEnd[2] ? nt.BeforeSpecialS : nt.InTagName;
    } else e === Dt.Slash ? this.state = nt.BeforeClosingTagName : (this.state = nt.Text, this.stateText(e));
  }
  stateInTagName(e) {
    fW(e) && (this.cbs.onopentagname(this.sectionStart, this.index), this.sectionStart = -1, this.state = nt.BeforeAttributeName, this.stateBeforeAttributeName(e));
  }
  stateBeforeClosingTagName(e) {
    Ug(e) || (e === Dt.Gt ? this.state = nt.Text : (this.state = this.isTagStartChar(e) ? nt.InClosingTagName : nt.InSpecialComment, this.sectionStart = this.index));
  }
  stateInClosingTagName(e) {
    (e === Dt.Gt || Ug(e)) && (this.cbs.onclosetag(this.sectionStart, this.index), this.sectionStart = -1, this.state = nt.AfterClosingTagName, this.stateAfterClosingTagName(e));
  }
  stateAfterClosingTagName(e) {
    (e === Dt.Gt || this.fastForwardTo(Dt.Gt)) && (this.state = nt.Text, this.baseState = nt.Text, this.sectionStart = this.index + 1);
  }
  stateBeforeAttributeName(e) {
    e === Dt.Gt ? (this.cbs.onopentagend(this.index), this.isSpecial ? (this.state = nt.InSpecialTag, this.sequenceIndex = 0) : this.state = nt.Text, this.baseState = this.state, this.sectionStart = this.index + 1) : e === Dt.Slash ? this.state = nt.InSelfClosingTag : Ug(e) || (this.state = nt.InAttributeName, this.sectionStart = this.index);
  }
  stateInSelfClosingTag(e) {
    e === Dt.Gt ? (this.cbs.onselfclosingtag(this.index), this.state = nt.Text, this.baseState = nt.Text, this.sectionStart = this.index + 1, this.isSpecial = !1) : Ug(e) || (this.state = nt.BeforeAttributeName, this.stateBeforeAttributeName(e));
  }
  stateInAttributeName(e) {
    (e === Dt.Eq || fW(e)) && (this.cbs.onattribname(this.sectionStart, this.index), this.sectionStart = -1, this.state = nt.AfterAttributeName, this.stateAfterAttributeName(e));
  }
  stateAfterAttributeName(e) {
    e === Dt.Eq ? this.state = nt.BeforeAttributeValue : e === Dt.Slash || e === Dt.Gt ? (this.cbs.onattribend(Sp.NoValue, this.index), this.state = nt.BeforeAttributeName, this.stateBeforeAttributeName(e)) : Ug(e) || (this.cbs.onattribend(Sp.NoValue, this.index), this.state = nt.InAttributeName, this.sectionStart = this.index);
  }
  stateBeforeAttributeValue(e) {
    e === Dt.DoubleQuote ? (this.state = nt.InAttributeValueDq, this.sectionStart = this.index + 1) : e === Dt.SingleQuote ? (this.state = nt.InAttributeValueSq, this.sectionStart = this.index + 1) : Ug(e) || (this.sectionStart = this.index, this.state = nt.InAttributeValueNq, this.stateInAttributeValueNoQuotes(e));
  }
  handleInAttributeValue(e, r) {
    e === r || !this.decodeEntities && this.fastForwardTo(r) ? (this.cbs.onattribdata(this.sectionStart, this.index), this.sectionStart = -1, this.cbs.onattribend(r === Dt.DoubleQuote ? Sp.Double : Sp.Single, this.index), this.state = nt.BeforeAttributeName) : this.decodeEntities && e === Dt.Amp && (this.baseState = this.state, this.state = nt.BeforeEntity);
  }
  stateInAttributeValueDoubleQuotes(e) {
    this.handleInAttributeValue(e, Dt.DoubleQuote);
  }
  stateInAttributeValueSingleQuotes(e) {
    this.handleInAttributeValue(e, Dt.SingleQuote);
  }
  stateInAttributeValueNoQuotes(e) {
    Ug(e) || e === Dt.Gt ? (this.cbs.onattribdata(this.sectionStart, this.index), this.sectionStart = -1, this.cbs.onattribend(Sp.Unquoted, this.index), this.state = nt.BeforeAttributeName, this.stateBeforeAttributeName(e)) : this.decodeEntities && e === Dt.Amp && (this.baseState = this.state, this.state = nt.BeforeEntity);
  }
  stateBeforeDeclaration(e) {
    e === Dt.OpeningSquareBracket ? (this.state = nt.CDATASequence, this.sequenceIndex = 0) : this.state = e === Dt.Dash ? nt.BeforeComment : nt.InDeclaration;
  }
  stateInDeclaration(e) {
    (e === Dt.Gt || this.fastForwardTo(Dt.Gt)) && (this.cbs.ondeclaration(this.sectionStart, this.index), this.state = nt.Text, this.sectionStart = this.index + 1);
  }
  stateInProcessingInstruction(e) {
    (e === Dt.Gt || this.fastForwardTo(Dt.Gt)) && (this.cbs.onprocessinginstruction(this.sectionStart, this.index), this.state = nt.Text, this.sectionStart = this.index + 1);
  }
  stateBeforeComment(e) {
    e === Dt.Dash ? (this.state = nt.InCommentLike, this.currentSequence = bx.CommentEnd, this.sequenceIndex = 2, this.sectionStart = this.index + 1) : this.state = nt.InDeclaration;
  }
  stateInSpecialComment(e) {
    (e === Dt.Gt || this.fastForwardTo(Dt.Gt)) && (this.cbs.oncomment(this.sectionStart, this.index, 0), this.state = nt.Text, this.sectionStart = this.index + 1);
  }
  stateBeforeSpecialS(e) {
    let r = e | 32;
    r === bx.ScriptEnd[3] ? this.startSpecial(bx.ScriptEnd, 4) : r === bx.StyleEnd[3] ? this.startSpecial(bx.StyleEnd, 4) : (this.state = nt.InTagName, this.stateInTagName(e));
  }
  stateBeforeEntity(e) {
    this.entityExcess = 1, this.entityResult = 0, e === Dt.Number ? this.state = nt.BeforeNumericEntity : e === Dt.Amp || (this.trieIndex = 0, this.trieCurrent = this.entityTrie[0], this.state = nt.InNamedEntity, this.stateInNamedEntity(e));
  }
  stateInNamedEntity(e) {
    if (this.entityExcess += 1, this.trieIndex = XTe(this.entityTrie, this.trieCurrent, this.trieIndex + 1, e), this.trieIndex < 0) {
      this.emitNamedEntity(), this.index--;
      return;
    }
    this.trieCurrent = this.entityTrie[this.trieIndex];
    let r = this.trieCurrent & Vd.VALUE_LENGTH;
    if (r) {
      let n = (r >> 14) - 1;
      if (!this.allowLegacyEntity() && e !== Dt.Semi) this.trieIndex += n;else {
        let i = this.index - this.entityExcess + 1;
        i > this.sectionStart && this.emitPartial(this.sectionStart, i), this.entityResult = this.trieIndex, this.trieIndex += n, this.entityExcess = 0, this.sectionStart = this.index + 1, n === 0 && this.emitNamedEntity();
      }
    }
  }
  emitNamedEntity() {
    if (this.state = this.baseState, this.entityResult === 0) return;
    switch ((this.entityTrie[this.entityResult] & Vd.VALUE_LENGTH) >> 14) {
      case 1:
        {
          this.emitCodePoint(this.entityTrie[this.entityResult] & ~Vd.VALUE_LENGTH);
          break;
        }
      case 2:
        {
          this.emitCodePoint(this.entityTrie[this.entityResult + 1]);
          break;
        }
      case 3:
        this.emitCodePoint(this.entityTrie[this.entityResult + 1]), this.emitCodePoint(this.entityTrie[this.entityResult + 2]);
    }
  }
  stateBeforeNumericEntity(e) {
    (e | 32) === Dt.LowerX ? (this.entityExcess++, this.state = nt.InHexEntity) : (this.state = nt.InNumericEntity, this.stateInNumericEntity(e));
  }
  emitNumericEntity(e) {
    let r = this.index - this.entityExcess - 1;
    r + 2 + +(this.state === nt.InHexEntity) !== this.index && (r > this.sectionStart && this.emitPartial(this.sectionStart, r), this.sectionStart = this.index + Number(e), this.emitCodePoint(lO(this.entityResult))), this.state = this.baseState;
  }
  stateInNumericEntity(e) {
    e === Dt.Semi ? this.emitNumericEntity(!0) : cPt(e) ? (this.entityResult = this.entityResult * 10 + (e - Dt.Zero), this.entityExcess++) : (this.allowLegacyEntity() ? this.emitNumericEntity(!1) : this.state = this.baseState, this.index--);
  }
  stateInHexEntity(e) {
    e === Dt.Semi ? this.emitNumericEntity(!0) : cPt(e) ? (this.entityResult = this.entityResult * 16 + (e - Dt.Zero), this.entityExcess++) : zCn(e) ? (this.entityResult = this.entityResult * 16 + ((e | 32) - Dt.LowerA + 10), this.entityExcess++) : (this.allowLegacyEntity() ? this.emitNumericEntity(!1) : this.state = this.baseState, this.index--);
  }
  allowLegacyEntity() {
    return !this.xmlMode && (this.baseState === nt.Text || this.baseState === nt.InSpecialTag);
  }
  cleanup() {
    this.running && this.sectionStart !== this.index && (this.state === nt.Text || this.state === nt.InSpecialTag && this.sequenceIndex === 0 ? (this.cbs.ontext(this.sectionStart, this.index), this.sectionStart = this.index) : (this.state === nt.InAttributeValueDq || this.state === nt.InAttributeValueSq || this.state === nt.InAttributeValueNq) && (this.cbs.onattribdata(this.sectionStart, this.index), this.sectionStart = this.index));
  }
  shouldContinue() {
    return this.index < this.buffer.length + this.offset && this.running;
  }
  parse() {
    for (; this.shouldContinue();) {
      let e = this.buffer.charCodeAt(this.index - this.offset);
      switch (this.state) {
        case nt.Text:
          {
            this.stateText(e);
            break;
          }
        case nt.SpecialStartSequence:
          {
            this.stateSpecialStartSequence(e);
            break;
          }
        case nt.InSpecialTag:
          {
            this.stateInSpecialTag(e);
            break;
          }
        case nt.CDATASequence:
          {
            this.stateCDATASequence(e);
            break;
          }
        case nt.InAttributeValueDq:
          {
            this.stateInAttributeValueDoubleQuotes(e);
            break;
          }
        case nt.InAttributeName:
          {
            this.stateInAttributeName(e);
            break;
          }
        case nt.InCommentLike:
          {
            this.stateInCommentLike(e);
            break;
          }
        case nt.InSpecialComment:
          {
            this.stateInSpecialComment(e);
            break;
          }
        case nt.BeforeAttributeName:
          {
            this.stateBeforeAttributeName(e);
            break;
          }
        case nt.InTagName:
          {
            this.stateInTagName(e);
            break;
          }
        case nt.InClosingTagName:
          {
            this.stateInClosingTagName(e);
            break;
          }
        case nt.BeforeTagName:
          {
            this.stateBeforeTagName(e);
            break;
          }
        case nt.AfterAttributeName:
          {
            this.stateAfterAttributeName(e);
            break;
          }
        case nt.InAttributeValueSq:
          {
            this.stateInAttributeValueSingleQuotes(e);
            break;
          }
        case nt.BeforeAttributeValue:
          {
            this.stateBeforeAttributeValue(e);
            break;
          }
        case nt.BeforeClosingTagName:
          {
            this.stateBeforeClosingTagName(e);
            break;
          }
        case nt.AfterClosingTagName:
          {
            this.stateAfterClosingTagName(e);
            break;
          }
        case nt.BeforeSpecialS:
          {
            this.stateBeforeSpecialS(e);
            break;
          }
        case nt.InAttributeValueNq:
          {
            this.stateInAttributeValueNoQuotes(e);
            break;
          }
        case nt.InSelfClosingTag:
          {
            this.stateInSelfClosingTag(e);
            break;
          }
        case nt.InDeclaration:
          {
            this.stateInDeclaration(e);
            break;
          }
        case nt.BeforeDeclaration:
          {
            this.stateBeforeDeclaration(e);
            break;
          }
        case nt.BeforeComment:
          {
            this.stateBeforeComment(e);
            break;
          }
        case nt.InProcessingInstruction:
          {
            this.stateInProcessingInstruction(e);
            break;
          }
        case nt.InNamedEntity:
          {
            this.stateInNamedEntity(e);
            break;
          }
        case nt.BeforeEntity:
          {
            this.stateBeforeEntity(e);
            break;
          }
        case nt.InHexEntity:
          {
            this.stateInHexEntity(e);
            break;
          }
        case nt.InNumericEntity:
          {
            this.stateInNumericEntity(e);
            break;
          }
        default:
          this.stateBeforeNumericEntity(e);
      }
      this.index++;
    }
    this.cleanup();
  }
  finish() {
    this.state === nt.InNamedEntity && this.emitNamedEntity(), this.sectionStart < this.index && this.handleTrailingData(), this.cbs.onend();
  }
  handleTrailingData() {
    let e = this.buffer.length + this.offset;
    this.state === nt.InCommentLike ? this.currentSequence === bx.CdataEnd ? this.cbs.oncdata(this.sectionStart, e, 0) : this.cbs.oncomment(this.sectionStart, e, 0) : this.state === nt.InNumericEntity && this.allowLegacyEntity() ? this.emitNumericEntity(!1) : this.state === nt.InHexEntity && this.allowLegacyEntity() ? this.emitNumericEntity(!1) : this.state === nt.InTagName || this.state === nt.BeforeAttributeName || this.state === nt.BeforeAttributeValue || this.state === nt.AfterAttributeName || this.state === nt.InAttributeName || this.state === nt.InAttributeValueSq || this.state === nt.InAttributeValueDq || this.state === nt.InAttributeValueNq || this.state === nt.InClosingTagName || this.cbs.ontext(this.sectionStart, e);
  }
  emitPartial(e, r) {
    this.baseState !== nt.Text && this.baseState !== nt.InSpecialTag ? this.cbs.onattribdata(e, r) : this.cbs.ontext(e, r);
  }
  emitCodePoint(e) {
    this.baseState !== nt.Text && this.baseState !== nt.InSpecialTag ? this.cbs.onattribentity(e) : this.cbs.ontextentity(e);
  }
};
var JS = new Set(["input", "option", "optgroup", "select", "button", "datalist", "textarea"]);
var Wi = new Set(["p"]);
var uPt = new Set(["thead", "tbody"]);
var xPt = new Set(["dd", "dt"]);
var lPt = new Set(["rt", "rp"]);
var YCn = new Map([["tr", new Set(["tr", "th", "td"])], ["th", new Set(["th"])], ["td", new Set(["thead", "th", "td"])], ["body", new Set(["head", "link", "script"])], ["li", new Set(["li"])], ["p", Wi], ["h1", Wi], ["h2", Wi], ["h3", Wi], ["h4", Wi], ["h5", Wi], ["h6", Wi], ["select", JS], ["input", JS], ["output", JS], ["button", JS], ["datalist", JS], ["textarea", JS], ["option", new Set(["option"])], ["optgroup", new Set(["optgroup", "option"])], ["dd", xPt], ["dt", xPt], ["address", Wi], ["article", Wi], ["aside", Wi], ["blockquote", Wi], ["details", Wi], ["div", Wi], ["dl", Wi], ["fieldset", Wi], ["figcaption", Wi], ["figure", Wi], ["footer", Wi], ["form", Wi], ["header", Wi], ["hr", Wi], ["main", Wi], ["nav", Wi], ["ol", Wi], ["pre", Wi], ["section", Wi], ["table", Wi], ["ul", Wi], ["rt", lPt], ["rp", lPt], ["tbody", uPt], ["tfoot", uPt]]);
var KCn = new Set(["area", "base", "basefont", "br", "col", "command", "embed", "frame", "hr", "img", "input", "isindex", "keygen", "link", "meta", "param", "source", "track", "wbr"]);
var dPt = new Set(["math", "svg"]);
var fPt = new Set(["mi", "mo", "mn", "ms", "mtext", "annotation-xml", "foreignobject", "desc", "title"]);
var WCn = /\s|\//;
var OO = class {
  constructor(e, r = {}) {
    var n, i, s, a, o;
    this.options = r, this.startIndex = 0, this.endIndex = 0, this.openTagStart = 0, this.tagname = "", this.attribname = "", this.attribvalue = "", this.attribs = null, this.stack = [], this.foreignContext = [], this.buffers = [], this.bufferOffset = 0, this.writeIndex = 0, this.ended = !1, this.cbs = e ?? {}, this.lowerCaseTagNames = (n = r.lowerCaseTags) !== null && n !== void 0 ? n : !r.xmlMode, this.lowerCaseAttributeNames = (i = r.lowerCaseAttributeNames) !== null && i !== void 0 ? i : !r.xmlMode, this.tokenizer = new ((s = r.Tokenizer) !== null && s !== void 0 ? s : WS)(this.options, this), (o = (a = this.cbs).onparserinit) === null || o === void 0 || o.call(a, this);
  }
  ontext(e, r) {
    var n, i;
    let s = this.getSlice(e, r);
    this.endIndex = r - 1, (i = (n = this.cbs).ontext) === null || i === void 0 || i.call(n, s), this.startIndex = r;
  }
  ontextentity(e) {
    var r, n;
    let i = this.tokenizer.getSectionStart();
    this.endIndex = i - 1, (n = (r = this.cbs).ontext) === null || n === void 0 || n.call(r, kS(e)), this.startIndex = i;
  }
  isVoidElement(e) {
    return !this.options.xmlMode && KCn.has(e);
  }
  onopentagname(e, r) {
    this.endIndex = r;
    let n = this.getSlice(e, r);
    this.lowerCaseTagNames && (n = n.toLowerCase()), this.emitOpenTag(n);
  }
  emitOpenTag(e) {
    var r, n, i, s;
    this.openTagStart = this.startIndex, this.tagname = e;
    let a = !this.options.xmlMode && YCn.get(e);
    if (a) for (; this.stack.length > 0 && a.has(this.stack[this.stack.length - 1]);) {
      let o = this.stack.pop();
      (n = (r = this.cbs).onclosetag) === null || n === void 0 || n.call(r, o, !0);
    }
    this.isVoidElement(e) || (this.stack.push(e), dPt.has(e) ? this.foreignContext.push(!0) : fPt.has(e) && this.foreignContext.push(!1)), (s = (i = this.cbs).onopentagname) === null || s === void 0 || s.call(i, e), this.cbs.onopentag && (this.attribs = {});
  }
  endOpenTag(e) {
    var r, n;
    this.startIndex = this.openTagStart, this.attribs && ((n = (r = this.cbs).onopentag) === null || n === void 0 || n.call(r, this.tagname, this.attribs, e), this.attribs = null), this.cbs.onclosetag && this.isVoidElement(this.tagname) && this.cbs.onclosetag(this.tagname, !0), this.tagname = "";
  }
  onopentagend(e) {
    this.endIndex = e, this.endOpenTag(!1), this.startIndex = e + 1;
  }
  onclosetag(e, r) {
    var n, i, s, a, o, c;
    this.endIndex = r;
    let u = this.getSlice(e, r);
    if (this.lowerCaseTagNames && (u = u.toLowerCase()), (dPt.has(u) || fPt.has(u)) && this.foreignContext.pop(), this.isVoidElement(u)) !this.options.xmlMode && u === "br" && ((i = (n = this.cbs).onopentagname) === null || i === void 0 || i.call(n, "br"), (a = (s = this.cbs).onopentag) === null || a === void 0 || a.call(s, "br", {}, !0), (c = (o = this.cbs).onclosetag) === null || c === void 0 || c.call(o, "br", !1));else {
      let x = this.stack.lastIndexOf(u);
      if (x !== -1) {
        if (this.cbs.onclosetag) {
          let l = this.stack.length - x;
          for (; l--;) this.cbs.onclosetag(this.stack.pop(), l !== 0);
        } else this.stack.length = x;
      } else !this.options.xmlMode && u === "p" && (this.emitOpenTag("p"), this.closeCurrentTag(!0));
    }
    this.startIndex = r + 1;
  }
  onselfclosingtag(e) {
    this.endIndex = e, this.options.xmlMode || this.options.recognizeSelfClosing || this.foreignContext[this.foreignContext.length - 1] ? (this.closeCurrentTag(!1), this.startIndex = e + 1) : this.onopentagend(e);
  }
  closeCurrentTag(e) {
    var r, n;
    let i = this.tagname;
    this.endOpenTag(e), this.stack[this.stack.length - 1] === i && ((n = (r = this.cbs).onclosetag) === null || n === void 0 || n.call(r, i, !e), this.stack.pop());
  }
  onattribname(e, r) {
    this.startIndex = e;
    let n = this.getSlice(e, r);
    this.attribname = this.lowerCaseAttributeNames ? n.toLowerCase() : n;
  }
  onattribdata(e, r) {
    this.attribvalue += this.getSlice(e, r);
  }
  onattribentity(e) {
    this.attribvalue += kS(e);
  }
  onattribend(e, r) {
    var n, i;
    this.endIndex = r, (i = (n = this.cbs).onattribute) === null || i === void 0 || i.call(n, this.attribname, this.attribvalue, e === Sp.Double ? "\"" : e === Sp.Single ? "'" : e === Sp.NoValue ? void 0 : null), this.attribs && !Object.prototype.hasOwnProperty.call(this.attribs, this.attribname) && (this.attribs[this.attribname] = this.attribvalue), this.attribvalue = "";
  }
  getInstructionName(e) {
    let r = e.search(WCn),
      n = r < 0 ? e : e.substr(0, r);
    return this.lowerCaseTagNames && (n = n.toLowerCase()), n;
  }
  ondeclaration(e, r) {
    this.endIndex = r;
    let n = this.getSlice(e, r);
    if (this.cbs.onprocessinginstruction) {
      let i = this.getInstructionName(n);
      this.cbs.onprocessinginstruction(`!${i}`, `!${n}`);
    }
    this.startIndex = r + 1;
  }
  onprocessinginstruction(e, r) {
    this.endIndex = r;
    let n = this.getSlice(e, r);
    if (this.cbs.onprocessinginstruction) {
      let i = this.getInstructionName(n);
      this.cbs.onprocessinginstruction(`?${i}`, `?${n}`);
    }
    this.startIndex = r + 1;
  }
  oncomment(e, r, n) {
    var i, s, a, o;
    this.endIndex = r, (s = (i = this.cbs).oncomment) === null || s === void 0 || s.call(i, this.getSlice(e, r - n)), (o = (a = this.cbs).oncommentend) === null || o === void 0 || o.call(a), this.startIndex = r + 1;
  }
  oncdata(e, r, n) {
    var i, s, a, o, c, u, x, l, d, f;
    this.endIndex = r;
    let p = this.getSlice(e, r - n);
    this.options.xmlMode || this.options.recognizeCDATA ? ((s = (i = this.cbs).oncdatastart) === null || s === void 0 || s.call(i), (o = (a = this.cbs).ontext) === null || o === void 0 || o.call(a, p), (u = (c = this.cbs).oncdataend) === null || u === void 0 || u.call(c)) : ((l = (x = this.cbs).oncomment) === null || l === void 0 || l.call(x, `[CDATA[${p}]]`), (f = (d = this.cbs).oncommentend) === null || f === void 0 || f.call(d)), this.startIndex = r + 1;
  }
  onend() {
    var e, r;
    if (this.cbs.onclosetag) {
      this.endIndex = this.startIndex;
      for (let n = this.stack.length; n > 0; this.cbs.onclosetag(this.stack[--n], !0));
    }
    (r = (e = this.cbs).onend) === null || r === void 0 || r.call(e);
  }
  reset() {
    var e, r, n, i;
    (r = (e = this.cbs).onreset) === null || r === void 0 || r.call(e), this.tokenizer.reset(), this.tagname = "", this.attribname = "", this.attribs = null, this.stack.length = 0, this.startIndex = 0, this.endIndex = 0, (i = (n = this.cbs).onparserinit) === null || i === void 0 || i.call(n, this), this.buffers.length = 0, this.bufferOffset = 0, this.writeIndex = 0, this.ended = !1;
  }
  parseComplete(e) {
    this.reset(), this.end(e);
  }
  getSlice(e, r) {
    for (; e - this.bufferOffset >= this.buffers[0].length;) this.shiftBuffer();
    let n = this.buffers[0].slice(e - this.bufferOffset, r - this.bufferOffset);
    for (; r - this.bufferOffset > this.buffers[0].length;) this.shiftBuffer(), n += this.buffers[0].slice(0, r - this.bufferOffset);
    return n;
  }
  shiftBuffer() {
    this.bufferOffset += this.buffers[0].length, this.writeIndex--, this.buffers.shift();
  }
  write(e) {
    var r, n;
    if (this.ended) {
      (n = (r = this.cbs).onerror) === null || n === void 0 || n.call(r, new Error(".write() after done!"));
      return;
    }
    this.buffers.push(e), this.tokenizer.running && (this.tokenizer.write(e), this.writeIndex++);
  }
  end(e) {
    var r, n;
    if (this.ended) {
      (n = (r = this.cbs).onerror) === null || n === void 0 || n.call(r, new Error(".end() after done!"));
      return;
    }
    e && this.write(e), this.ended = !0, this.tokenizer.end();
  }
  pause() {
    this.tokenizer.pause();
  }
  resume() {
    for (this.tokenizer.resume(); this.tokenizer.running && this.writeIndex < this.buffers.length;) this.tokenizer.write(this.buffers[this.writeIndex++]);
    this.ended && this.tokenizer.end();
  }
  parseChunk(e) {
    this.write(e);
  }
  done(e) {
    this.end(e);
  }
};
function pPt(t, e) {
  let r = new OS(void 0, e);
  return new OO(r, e).end(t), r.root;
}
var JCn = iDt((t, e, r, n) => e.xmlMode || e._useHtmlParser2 ? pPt(t, e) : aPt(t, e, r, n));
var lt = lDt(JCn, (t, e) => e.xmlMode || e._useHtmlParser2 ? IK(t, e) : oPt(t));
var XCn = lt([]);
var {
  contains: ZCn
} = o7;
var {
  merge: e8n
} = o7;
var {
  parseHTML: t8n
} = o7;
var {
  root: r8n
} = o7;
var pkt = He(require("https"), 1);
var hkt = He(require("http"), 1);
var B9n = Number.parseInt(process.env.CATPAW_REQ_TIMEOUT_MS || "20000", 10) || 2e4;
var M9n = Me.create({
  timeout: B9n,
  httpsAgent: new pkt.default.Agent({
    keepAlive: !1,
    rejectUnauthorized: !1,
    maxCachedSessions: 0
  }),
  httpAgent: new hkt.default.Agent({
    keepAlive: !1
  }),
  proxy: !1
});
var Se = M9n;
function hAe(t) {
  let e = new Map(),
    r = n => {
      let i = new URL(n);
      return [...e.values()].filter(s => s.expires > Date.now() && (i.hostname === s.domain || s.subdomains && i.hostname.endsWith("." + s.domain)) && (i.pathname === s.path || i.pathname.startsWith(s.path) && (s.path.endsWith("/") || i.pathname[s.path.length] === "/")) && (!s.secure || i.protocol === "https:")).sort((s, a) => a.path.length - s.path.length).map(s => s.name + "=" + s.value).join("; ");
    };
  return {
    clear() {
      e.clear();
    },
    cookieHeader: r,
    async request(n, i = {}) {
      let s = Date.now() + (i.timeout ?? 30e3),
        a = i.method || "GET",
        o = i.data;
      for (let c = 0; c < 6; c++) {
        let u = new URL(n),
          x = r(n),
          l = Math.min(15e3, s - Date.now());
        if (l <= 0) throw new Error("站点请求超时");
        let d;
        try {
          d = await Se.request({
            url: n,
            method: a,
            data: o,
            headers: {
              ...t,
              ...i.headers,
              ...(x ? {
                Cookie: x
              } : {})
            },
            responseType: "text",
            timeout: l,
            maxRedirects: 0,
            maxContentLength: 4 * 1024 * 1024,
            validateStatus: () => !0
          });
        } catch (error) {
          if (c === 0 && Date.now() < s && ["ECONNABORTED", "ETIMEDOUT", "ECONNRESET", "EAI_AGAIN"].includes(error.code)) continue;
          throw error;
        }
        let f = d.headers?.["set-cookie"];
        for (let p of Array.isArray(f) ? f : f ? [f] : []) {
          let h = p.split(";").map(R => R.trim()),
            m = h[0].indexOf("=");
          if (m < 1) continue;
          let g = Object.fromEntries(h.slice(1).map(R => {
              let D = R.indexOf("=");
              return [R.slice(0, D < 0 ? void 0 : D).toLowerCase(), D < 0 ? !0 : R.slice(D + 1)];
            })),
            y = String(g.domain || u.hostname).replace(/^\./, "").toLowerCase();
          if (u.hostname !== y && !u.hostname.endsWith("." + y)) continue;
          let b = h[0].slice(0, m),
            A = String(g.path || "").startsWith("/") ? g.path : u.pathname.slice(0, u.pathname.lastIndexOf("/")) || "/",
            _ = Number(g["max-age"]),
            I = Date.parse(g.expires),
            w = g["max-age"] != null && Number.isFinite(_) ? Date.now() + _ * 1e3 : Number.isFinite(I) ? I : Date.now() + 7200 * 1e3,
            C = JSON.stringify([y, A, b]);
          w <= Date.now() ? e.delete(C) : e.set(C, {
            name: b,
            value: h[0].slice(m + 1),
            domain: y,
            path: A,
            subdomains: !!g.domain,
            secure: !!g.secure,
            expires: w
          });
        }
        if ([301, 302, 303, 307, 308].includes(d.status) && d.headers?.location) {
          n = new URL(d.headers.location, n).href, (d.status === 303 || [301, 302].includes(d.status) && a === "POST") && (a = "GET", o = void 0);
          continue;
        }
        if (d.status !== 200) throw new Error("站点返回 HTTP " + d.status);
        return String(d.data);
      }
      throw new Error("站点重定向次数过多");
    }
  };
}
var W2 = "https://dmbus.cc";
var uOr = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36";
var $u = t => String(t ?? "").trim();
var xOr = t => $u(t).replace(/[$#]/g, " ");
var lOr = t => Number.isSafeInteger(Number(t)) && Number(t) > 0 ? Number(t) : 1;
var gAe = (t, e = W2) => {
  try {
    let r = new URL($u(t), e);
    return t && /^https?:$/.test(r.protocol) ? r.href : "";
  } catch {
    return "";
  }
};
function mAe(t, e) {
  let r = lt(t),
    n = new Map();
  for (let a of r(".v_list li").toArray()) {
    let o = r(a).find("a.title").first(),
      c = o.attr("href")?.match(/^\/v\/(\d+)\.html$/)?.[1];
    c && n.set(c, {
      vod_id: c,
      vod_name: $u(o.attr("title") || o.text()),
      vod_pic: gAe(r(a).find(".cover").attr("data-bg")),
      vod_remarks: $u(r(a).find(".desc").first().text())
    });
  }
  let i = [...n.values()].filter(a => a.vod_name),
    s = r(".pages a, .page a, .pagination a").toArray().map(a => Number(r(a).text())).filter(Number.isSafeInteger);
  return {
    page: e,
    pagecount: Math.max(e, i.length >= 36 ? e + 1 : e, ...s),
    limit: 36,
    list: i
  };
}
var dOr = {
  meta: {
    key: "dmbus",
    name: "「直」动漫巴士",
    type: 3
  },
  api: async t => {
    let e = {
        "User-Agent": uOr,
        Referer: W2 + "/"
      },
      r = hAe(e),
      n,
      i = 0;
    t.post("/init", async () => ({})), t.post("/home", async () => {
      if (n && i > Date.now()) return n;
      let s = [["1", "国漫"], ["2", "日漫"], ["3", "欧美"], ["4", "电影"]].map(([o, c]) => ({
          type_id: o,
          type_name: c
        })),
        a = {};
      let results = await Promise.allSettled(s.map(async o => {
        let c = lt(await r.request(W2 + "/list-" + o.type_id + ".html", { timeout: 8e3 })),
          u = {
            sort: new Map(),
            class: new Map([["", "全部"]]),
            year: new Map([["", "全部"]])
          };
        for (let l of c(`a[href^="/show-${o.type_id}-"]`).toArray()) {
          let d = (c(l).attr("href") || "").replace(/^\/show-/, "").replace(/\.html$/, "").split("-");
          for (let [f, p] of [["sort", 2], ["class", 3], ["year", 5]]) {
            if (!d[p]) continue;
            let h = decodeURIComponent(d[p]);
            u[f].has(h) || u[f].set(h, h);
          }
        }
        let x = {
          time: "最新",
          hits: "最热",
          score: "评分"
        };
        a[o.type_id] = Object.entries(u).filter(([, l]) => l.size > 1).map(([l, d]) => ({
          key: l,
          name: "",
          init: l === "sort" && d.has("time") ? "time" : "",
          value: [...d].map(([f, p]) => ({
            n: l === "sort" && x[f] || p,
            v: f
          }))
        }));
      }));
      let incomplete = results.some(result => result.status === "rejected");
      n = {
        class: s,
        filters: a,
        ...(incomplete ? { warning: "部分分类的筛选暂时不可用" } : {})
      };
      i = Date.now() + (incomplete ? 20 : 300) * 1e3;
      return n;
    }), t.post("/category", async s => {
      let a = s.body || {},
        o = lOr(a.page),
        c = a.filters || {},
        u = $u(a.id);
      if (!/^[1-4]$/.test(u)) return mAe("", o);
      let x = [$u(c.sort), $u(c.class), $u(c.year)],
        l = x.some(Boolean) ? "/show-" + [u, "", x[0], encodeURIComponent(x[1]), "", x[2], o > 1 ? o : ""].join("-") + ".html" : "/list-" + u + (o > 1 ? "-" + o : "") + ".html";
      return mAe(await r.request(W2 + l), o);
    }), t.post("/search", async s => {
      let a = $u(s.body?.wd),
        o = lOr(s.body?.page);
      if (!a) return mAe("", o);
      let c = new URLSearchParams({
        wd: a
      });
      return o > 1 && c.set("page", String(o)), mAe(await r.request(W2 + "/s----------.html?" + c), o);
    }), t.post("/detail", async s => {
      let a = s.body?.id,
        o = $u(Array.isArray(a) ? a[0] : a);
      if (!/^\d+$/.test(o)) return {
        list: []
      };
      let c = lt(await r.request(W2 + "/v/" + o + ".html")),
        u = {
          vod_id: o,
          vod_name: $u(c(".v_title a").first().text()),
          vod_pic: gAe(c("meta[property=\"og:image\"]").attr("content")),
          vod_content: $u(c("#intro p").text() || c("meta[property=\"og:description\"]").attr("content")),
          vod_year: $u(c("meta[property=\"og:video:release_date\"]").attr("content")),
          vod_remarks: $u(c(".v_desc .desc").first().text())
        },
        x = c(".play_from li").toArray().map(f => xOr(c(f).text())),
        l = new Map(),
        d = new Set();
      for (let f of c("a[href^=\"/p/\"]").toArray()) {
        let p = c(f),
          h = p.attr("href"),
          m = h?.match(new RegExp("^/p/" + o + "-(\\d+)-(\\d+)\\.html$"));
        !m || d.has(h) || (d.add(h), l.has(m[1]) || l.set(m[1], []), l.get(m[1]).push({
          number: Number(m[2]),
          name: xOr(p.text() || m[2]),
          path: h
        }));
      }
      return !u.vod_name || !l.size ? {
        list: []
      } : {
        list: [{
          ...u,
          vod_play_from: [...l.keys()].map((f, p) => x[p] || "线路" + f).join("$$$"),
          vod_play_url: [...l.values()].map(f => f.sort((p, h) => p.number - h.number).map(p => p.name + "$dbs:" + Buffer.from(p.path).toString("base64url")).join("#")).join("$$$")
        }]
      };
    }), t.post("/play", async s => {
      let a = {
          parse: 0,
          url: "",
          header: {},
          msg: "动漫巴士：无效的选集编号"
        },
        o = $u(s.body?.id);
      try {
        if (!o.startsWith("dbs:") || o.length > 8192) return a;
        let c = Buffer.from(o.slice(4), "base64url").toString();
        if (!/^\/p\/\d+-\d+-\d+\.html$/.test(c)) return a;
        // Keep a real playback page available when the upstream parser fails.
        a = { parse: 1, url: W2 + c, header: e };
        let u = lt(await r.request(W2 + c)),
          x = gAe(u("iframe").first().attr("src"), W2 + c);
        if (!x) return { ...a, msg: "动漫巴士：播放页没有返回解析入口" };
        a = { parse: 1, url: x, header: e };
        let l = await Se.get(x, {
            headers: e,
            responseType: "text",
            timeout: 12e3,
            maxContentLength: 1024 * 1024
          }),
          d = String(l.data).match(/window\.__HHJX_BOOTSTRAP__\s*=\s*(\{[\s\S]*?\});?\s*<\/script>/)?.[1];
        if (!d) return { ...a, msg: "动漫巴士：解析页面格式已变化，请使用网页播放" };
        let f = JSON.parse(d),
          p = {
            url: f.url,
            t: f.t,
            key: f.key,
            // The normal response can contain ext:"youku" and only a video ID.
            // This is the same fallback used by the upstream player for native HLS.
            client_fallback: !0
          };
        f.act === 99 && (p.act = 99);
        let h = await Se.post(new URL("/api/parse", x).href, JSON.stringify(p), {
            headers: {
              ...e,
              Referer: x,
              Origin: new URL(x).origin,
              ...(r.cookieHeader(x) ? { Cookie: r.cookieHeader(x) } : {}),
              "Content-Type": "application/json"
            },
            timeout: 12e3,
            maxContentLength: 256 * 1024
          }),
          m = typeof h.data == "string" ? JSON.parse(h.data) : h.data;
        if (!m || Number(m.code) !== 200) return {
          ...a, msg: "动漫巴士解析失败：" + $u(m?.msg || m?.message || "接口未返回媒体地址").slice(0, 160)
        };
        // URL() accepts a bare Youku ID as a relative path. It is not media.
        let g = /^(?:https?:\/\/|\/|\.\.?\/)/i.test($u(m.url)) ? gAe(m.url, x) : "";
        if (m.ext === "youku" || !g) return { ...a, msg: "动漫巴士：上游仅返回浏览器播放指令，请使用网页播放" };
        if (m.ext === "hls_rewrite") return { ...a, msg: "动漫巴士：此线路需要网页分片处理，请使用网页播放" };
        return {
          parse: m.ext === "link" ? 1 : 0,
          url: g,
          header: {
            "User-Agent": uOr,
            ...(m.referer === "never" ? {} : {
              Referer: m.referer || W2 + "/"
            })
          }
        };
      } catch (error) {
        return { ...a, msg: "动漫巴士播放解析失败：" + $u(error.message).slice(0, 160) };
      }
    });
  }
};

module.exports = dOr;
