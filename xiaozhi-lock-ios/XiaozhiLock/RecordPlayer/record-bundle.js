/* RecordVideo playback bundle. Includes @ray-js/video-streams-sdk@0.0.2 (RecordVideo subtree only), Copyright Tuya, MIT License. */
(function(){var __mods={},__cache={};
function __req(map){return function(id){var t=map[id];if(!t)return {};if(__cache[t])return __cache[t].exports;var m={exports:{}};__cache[t]=m;__mods[t](m,m.exports,__req(__maps[t]||{}));return m.exports;};}
var __maps={"record": {"events": "events", "../common/libwebav": "libwebav", "./utils": "recordUtils", "../utils": "utils", "../common/webgl": "webgl", "../components/pcmPlayer": "pcmPlayer"}, "recordUtils": {}, "utils": {"./constants": "constants"}, "constants": {}, "webgl": {}, "pcmPlayer": {}, "libwebav": {}, "events": {}};
__mods["record"]=function(module,exports,require){
"use strict";
var __awaiter = (this && this.__awaiter) || function (thisArg, _arguments, P, generator) {
    function adopt(value) { return value instanceof P ? value : new P(function (resolve) { resolve(value); }); }
    return new (P || (P = Promise))(function (resolve, reject) {
        function fulfilled(value) { try { step(generator.next(value)); } catch (e) { reject(e); } }
        function rejected(value) { try { step(generator["throw"](value)); } catch (e) { reject(e); } }
        function step(result) { result.done ? resolve(result.value) : adopt(result.value).then(fulfilled, rejected); }
        step((generator = generator.apply(thisArg, _arguments || [])).next());
    });
};
var __importDefault = (this && this.__importDefault) || function (mod) {
    return (mod && mod.__esModule) ? mod : { "default": mod };
};
Object.defineProperty(exports, "__esModule", { value: true });
const events_1 = require("events");
const libwebav_1 = __importDefault(require("../common/libwebav"));
const utils_1 = require("./utils");
const utils_2 = require("../utils");
const webgl_1 = require("../common/webgl");
const pcmPlayer_1 = require("../components/pcmPlayer");
//  监听事件类型：
// 视频的播放状态
class RecordVideo {
    constructor(props) {
        this.playVideo = () => __awaiter(this, void 0, void 0, function* () {
            if (!this.videoData.data.length)
                return;
            const { width, height } = this.videoData;
            const size = width * height;
            while (this.videoData.timeStamp.length && this.videoData.data.length) {
                const start = new Date().getTime();
                const currentData = this.videoData.data.slice(0, size * 4);
                this.webglPlayer.renderFrame(currentData, width, height, size, size / 4);
                this.videoData.data = this.videoData.data.slice(size * 4);
                const end = new Date().getTime();
                yield (0, utils_1.sleep)(this.videoData.timeStamp[this.videoData.timeStamp.length - 1] - end + start);
            }
        });
        this.ModuleData = {};
        this.status = 'unPlayed';
        this.event = new events_1.EventEmitter();
        this.event.emit(utils_1.Message.status, this.status);
        this.videoData = {
            data: new Uint8ClampedArray(),
            timeStamp: [],
            width: props.deviceWidth,
            height: props.deviceHeight,
        };
        this.voicePlayer = new pcmPlayer_1.PCMPlayer({
            // App 说统一固定为 16 bit
            encoding: '16bitInt',
            // 卡什说：目前不支持双通道，可以都按单通道处理，设备传的值是写死的
            channels: 1,
            flushingTime: 20,
        });
        this.initParams(props);
        this.fetchVideo(props);
    }
    initParams(props) {
        const { url, deviceWidth, deviceHeight, angle = 0 } = props;
        const httpUrl = url === null || url === void 0 ? void 0 : url.split('?')[0];
        const httpParams = url === null || url === void 0 ? void 0 : url.split('?')[1];
        const encodeURI = encodeURIComponent(httpParams.slice(5));
        this.videoUrl = `${httpUrl}?sign=${encodeURI}`;
        this.width = Number(deviceWidth) || 0;
        this.height = Number(deviceHeight) || 0;
        this.isVertical = Number(angle) === 90 || Number(angle) === 270;
        this.currentTime = 0;
        this.durations = 0;
        this.webglPlayer = new webgl_1.WebGLPlayer(props.canvas, {
            preserveDrawingBuffer: false,
            angle: Number(angle),
        });
    }
    // 获取视频资源
    fetchVideo(props) {
        return __awaiter(this, void 0, void 0, function* () {
            const { mediaKey, deviceWidth, deviceHeight, canvasWidth, canvasHeight } = props;
            const [Module, response] = yield Promise.all([(0, libwebav_1.default)(), fetch(this.videoUrl)]);
            this.webGLSize = this.getCanvasSize({ canvasWidth, canvasHeight, deviceWidth, deviceHeight });
            const handle = Module._webav_init(this.width, this.height);
            const keyTemp = (0, utils_2.intArrayFromString)(mediaKey);
            const keyBuffer = Module._malloc(mediaKey.length);
            Module.HEAPU8.set(keyTemp, keyBuffer);
            Module._webav_set_cloud_decrypt_key(handle, keyBuffer);
            const buffer = yield response.blob().then(data => data.arrayBuffer());
            const newBuffer = new Uint8Array(buffer);
            const cacheBuffer = Module._malloc(buffer.byteLength);
            Module.HEAPU8.set(newBuffer, cacheBuffer);
            this.status = 'ready';
            this.event.emit(utils_1.Message.status, this.status);
            this.ModuleData = {
                Module,
                handle,
                cacheBuffer,
                byteLength: buffer.byteLength,
            };
            return true;
        });
    }
    // 通过设备的宽高、角度以及canvasWidth  和 canvasHeight 适配出画布的大小，如果不传canvasWidth 和 canvasHeight，则根据手机尺寸适配
    getCanvasSize(params) {
        const { canvasWidth, canvasHeight, deviceWidth, deviceHeight } = params;
        const { width: screenWidth, height: screenHeight } = window.screen;
        const { webGLWidth, webGLHeight } = (0, utils_1.getWebGLSize)({
            screenWidth: canvasWidth || screenWidth,
            screenHeight: canvasHeight || screenHeight,
            deviceWidth,
            deviceHeight,
            isVertical: this.isVertical,
        });
        this.event.emit(utils_1.Message.canvasSize, {
            canvasWidth: Math.floor(webGLWidth),
            canvasHeight: Math.floor(webGLHeight),
        });
        return {
            webGLWidth,
            webGLHeight,
        };
    }
    // 监听视频播放的状态
    onStatusChange(callBack) {
        const ObjValue = Object.values(utils_1.Message);
        ObjValue.forEach((item) => {
            this.event.on(item, data => {
                callBack(item, data);
            });
        });
    }
    // 点击播放按钮
    startVideo() {
        this.videoData.timeStamp.length = 0;
        this.videoData.data = new Uint8ClampedArray();
        try {
            const { Module, handle, cacheBuffer, byteLength } = this.ModuleData;
            if (this.status === 'ready' || this.status === 'end') {
                Module._webav_local_file_start(handle, cacheBuffer, byteLength);
            }
            if (this.durations === 0) {
                this.durations = Module._webav_local_file_get_duration(handle);
            }
            this.event.emit(utils_1.Message.durations, this.durations);
            this.status = 'playing';
            this.event.emit(utils_1.Message.status, this.status);
            this.controlVideo();
            setTimeout(() => this.playVideo(), 0);
        }
        catch (error) {
            this.status = 'fail';
            this.event.emit(utils_1.Message.status, this.status);
        }
    }
    // 点击暂停视频
    pauseVideo() {
        this.status = 'pause';
        this.event.emit(utils_1.Message.status, this.status);
    }
    // 结束视频
    stopVideo() {
        this.voicePlayer = null;
        this.videoData = null;
    }
    // 视频呢播放后一直获取 frame
    controlVideo() {
        return __awaiter(this, void 0, void 0, function* () {
            while (this.status === 'playing') {
                const { width, height, data } = this.videoData;
                if (data.length <= width * height * 4) {
                    const { frame } = this.getFrameData();
                    if (frame === 0) {
                        this.status = 'end';
                        this.event.emit(utils_1.Message.status, this.status);
                    }
                }
                yield (0, utils_1.sleep)(0);
            }
        });
    }
    // 获取视频帧数据 && 音频播放
    getFrameData() {
        const { Module, handle } = this.ModuleData;
        const frame = Module._webav_local_file_get_frame(handle);
        const width = Module.HEAP32[frame >> 2];
        const height = Module.HEAP32[(frame + 4) >> 2];
        const curDuration = Module.HEAP32[(frame + 8) >> 2];
        let currentDuration = 0;
        if (curDuration - this.currentTime > 1000) {
            currentDuration = this.currentTime + 1000;
        }
        else {
            currentDuration = curDuration;
        }
        this.event.emit(utils_1.Message.currentDuration, currentDuration);
        this.currentTime = curDuration;
        const intervalTime = Module.HEAP32[(frame + 12) >> 2] - Module.HEAP32[(frame + 8) >> 2];
        const frameData = Module.HEAPU32[(frame + 16) >> 2];
        frame && width && height && this.renderVideo(frameData, width, height, Module, intervalTime);
        const audioCallback = Module.addFunction((codecType, sampleRate, bitWidth, channel, timestamp, pcmDataAddr, size) => {
            const pcmData = Module.HEAPU8.subarray(pcmDataAddr, pcmDataAddr + size);
            const pcmBuffer = new Uint8ClampedArray(pcmData);
            // 播放音频
            this.voicePlayer.option = {
                // App 说统一固定为 16 bit
                encoding: '16bitInt',
                // 卡什说：目前不支持双通道，可以都按单通道处理，设备传的值是写死的
                channels: 1,
                sampleRate,
                flushingTime: 20,
            };
            this.voicePlayer.feed(pcmBuffer);
        }, 'viiiiiii');
        Module._webav_set_audio_data_callback(handle, audioCallback);
        return { frame };
    }
    // 视频渲染
    renderVideo(frameData, width, height, Module, intervalTime) {
        const outArray = Module.HEAPU8.subarray(frameData, frameData + width * height * 4);
        const data = new Uint8ClampedArray(outArray);
        const tmp = new Uint8ClampedArray(this.videoData.data.length + data.length);
        tmp.set(this.videoData.data, 0);
        tmp.set(data, this.videoData.data.length);
        this.videoData.data = tmp;
        this.videoData.width = width;
        this.videoData.height = height;
        if (!this.webGLSize.webGLWidth || !this.webGLSize.webGLHeight) {
            const { width: screenWidth, height: screenHeight } = window.screen;
            const { webGLWidth, webGLHeight } = (0, utils_1.getWebGLSize)({
                screenWidth,
                screenHeight,
                deviceWidth: width,
                deviceHeight: height,
                isVertical: this.isVertical,
            });
            this.event.emit(utils_1.Message.canvasSize, {
                canvasWidth: Math.floor(webGLWidth),
                canvasHeight: Math.floor(webGLHeight),
            });
        }
        // 当设备少上报 1s, 小程序上按照 100 修改
        this.videoData.timeStamp.push(intervalTime > 200 ? 100 : intervalTime);
    }
}
exports.default = RecordVideo;

};
__mods["recordUtils"]=function(module,exports,require){
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.getWebGLSize = exports.sleep = exports.Message = void 0;
// 日志回放的监听事件
exports.Message = {
    status: 'status',
    durations: 'durations',
    canvasSize: 'canvasSize',
    currentDuration: 'currentDuration',
};
const sleep = (ms) => {
    return new Promise(resolve => setTimeout(resolve, ms));
};
exports.sleep = sleep;
// 通过设备的宽高、角度以及手机的屏幕大小适配出画布的大小
function getWebGLSize(params) {
    const { screenWidth, screenHeight, deviceWidth, deviceHeight, isVertical } = params;
    if (isVertical) {
        const ratioFromAngle = screenWidth / deviceHeight >= screenHeight / deviceWidth
            ? screenHeight / deviceWidth
            : screenWidth / deviceHeight;
        return {
            webGLWidth: deviceHeight * ratioFromAngle,
            webGLHeight: deviceWidth * ratioFromAngle,
        };
    }
    const ratioFromAngle = screenWidth / deviceWidth >= screenHeight / deviceHeight
        ? screenHeight / deviceHeight
        : screenWidth / deviceWidth;
    return {
        webGLWidth: deviceWidth * ratioFromAngle,
        webGLHeight: deviceHeight * ratioFromAngle,
    };
}
exports.getWebGLSize = getWebGLSize;

};
__mods["utils"]=function(module,exports,require){
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.createAudioContext = exports.getAudioData = exports.getBufferFromMedia = exports.getUserMedia = exports.getFormatedValue = exports.getMobileSystemParams = exports.supportWxVersion = exports.getMobileModel = exports.vConsole = exports.UTF8ArrayToString = exports.getDisplayTime = exports.getFillZero = exports.base64Decode = exports.getSessionIdAndDeviceId = exports.intArrayFromString = exports.stringToUTF8Array = exports.lengthBytesUTF8 = void 0;
const constants_1 = require("./constants");
function lengthBytesUTF8(str) {
    let len = 0;
    for (let i = 0; i < str.length; ++i) {
        let u = str.charCodeAt(i);
        if (u >= 0xd800 && u <= 0xdfff)
            u = (0x10000 + ((u & 0x3ff) << 10)) | (str.charCodeAt(++i) & 0x3ff);
        if (u <= 0x7f)
            ++len;
        else if (u <= 0x7ff)
            len += 2;
        else if (u <= 0xffff)
            len += 3;
        else
            len += 4;
    }
    return len;
}
exports.lengthBytesUTF8 = lengthBytesUTF8;
function stringToUTF8Array(str, heap, outIdx, maxBytesToWrite) {
    if (!(maxBytesToWrite > 0))
        return 0;
    const startIdx = outIdx;
    const endIdx = outIdx + maxBytesToWrite - 1; // -1 for string null terminator.
    for (let i = 0; i < str.length; ++i) {
        let u = str.charCodeAt(i); // possibly a lead surrogate
        if (u >= 0xd800 && u <= 0xdfff) {
            const u1 = str.charCodeAt(++i);
            u = (0x10000 + ((u & 0x3ff) << 10)) | (u1 & 0x3ff);
        }
        if (u <= 0x7f) {
            if (outIdx >= endIdx)
                break;
            heap[outIdx++] = u;
        }
        else if (u <= 0x7ff) {
            if (outIdx + 1 >= endIdx)
                break;
            heap[outIdx++] = 0xc0 | (u >> 6);
            heap[outIdx++] = 0x80 | (u & 63);
        }
        else if (u <= 0xffff) {
            if (outIdx + 2 >= endIdx)
                break;
            heap[outIdx++] = 0xe0 | (u >> 12);
            heap[outIdx++] = 0x80 | ((u >> 6) & 63);
            heap[outIdx++] = 0x80 | (u & 63);
        }
        else {
            if (outIdx + 3 >= endIdx)
                break;
            if (u > 0x10ffff)
                console.warn('Invalid Unicode code point 0x' +
                    u.toString(16) +
                    ' encountered when serializing a JS string to a UTF-8 string in wasm memory! (Valid unicode code points should be in range 0-0x10FFFF).');
            heap[outIdx++] = 0xf0 | (u >> 18);
            heap[outIdx++] = 0x80 | ((u >> 12) & 63);
            heap[outIdx++] = 0x80 | ((u >> 6) & 63);
            heap[outIdx++] = 0x80 | (u & 63);
        }
    }
    // Null-terminate the pointer to the buffer.
    heap[outIdx] = 0;
    return outIdx - startIdx;
}
exports.stringToUTF8Array = stringToUTF8Array;
function intArrayFromString(stringy, dontAddNull, length = 0) {
    const len = length > 0 ? length : lengthBytesUTF8(stringy) + 1;
    const u8array = new Array(len);
    const numBytesWritten = stringToUTF8Array(stringy, u8array, 0, u8array.length);
    if (dontAddNull)
        u8array.length = numBytesWritten;
    return u8array;
}
exports.intArrayFromString = intArrayFromString;
// 获取 sessionId 和 deviceId
function getSessionIdAndDeviceId(url) {
    const tokenIndex = url.indexOf('?token');
    const sessionIdAndDeviceId = url.substring(0, tokenIndex);
    const deviceIdIndex = sessionIdAndDeviceId.lastIndexOf('/');
    const sessionId = sessionIdAndDeviceId.substring(deviceIdIndex + 1);
    const sessionIdSubstr = sessionIdAndDeviceId.substring(0, deviceIdIndex);
    const sessionIdIndex = sessionIdSubstr.lastIndexOf('/');
    const deviceId = sessionIdSubstr.substring(sessionIdIndex + 1);
    return { sessionId, deviceId };
}
exports.getSessionIdAndDeviceId = getSessionIdAndDeviceId;
// base编码解密
const base64Decode = (url) => {
    let s = url;
    const base64hash = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    if (!s)
        return '';
    s = s.replace(/\s|=/g, '');
    let cur;
    let prev;
    let mod;
    let i = 0;
    const result = [];
    while (i < s.length) {
        cur = base64hash.indexOf(s.charAt(i));
        mod = i % 4;
        switch (mod) {
            case 0:
                // TODO
                break;
            case 1:
                result.push(String.fromCharCode((prev << 2) | (cur >> 4)));
                break;
            case 2:
                result.push(String.fromCharCode(((prev & 0x0f) << 4) | (cur >> 2)));
                break;
            case 3:
                result.push(String.fromCharCode(((prev & 3) << 6) | cur));
                break;
            default:
                break;
        }
        prev = cur;
        i++;
    }
    return result.join('');
};
exports.base64Decode = base64Decode;
const getFillZero = (n) => {
    return n < 10 ? `0${n}` : n;
};
exports.getFillZero = getFillZero;
const getDisplayTime = (d1) => {
    const d = Math.round(d1 / 1000);
    const s = Math.floor(d / 60);
    if (s > 0) {
        return (0, exports.getFillZero)(s) + ':' + (0, exports.getFillZero)(d - s * 60);
    }
    return '00:' + (0, exports.getFillZero)(d);
};
exports.getDisplayTime = getDisplayTime;
// 处理 C++ 传递过来的 string 类型
function UTF8ArrayToString(heapOrArray, idx, maxBytesToRead = 0) {
    const endIdx = idx + maxBytesToRead;
    let endPtr = idx;
    let str = '';
    const UTF8Decoder = typeof TextDecoder !== 'undefined' ? new TextDecoder('utf8') : undefined;
    while (heapOrArray[endPtr] && !(endPtr >= endIdx))
        ++endPtr;
    if (endPtr - idx > 16 && heapOrArray.buffer && UTF8Decoder) {
        return UTF8Decoder.decode(heapOrArray.subarray(idx, endPtr));
    }
    while (idx < endPtr) {
        let u0 = heapOrArray[idx++];
        if (!(u0 & 128)) {
            str += String.fromCharCode(u0);
            /* eslint-disable no-continue */
            continue;
        }
        const u1 = heapOrArray[idx++] & 63;
        if ((u0 & 224) === 192) {
            str += String.fromCharCode(((u0 & 31) << 6) | u1);
            continue;
        }
        const u2 = heapOrArray[idx++] & 63;
        if ((u0 & 240) === 224) {
            u0 = ((u0 & 15) << 12) | (u1 << 6) | u2;
        }
        else {
            u0 = ((u0 & 7) << 18) | (u1 << 12) | (u2 << 6) | (heapOrArray[idx++] & 63);
        }
        if (u0 < 65536) {
            str += String.fromCharCode(u0);
        }
        else {
            const ch = u0 - 65536;
            str += String.fromCharCode(55296 | (ch >> 10), 56320 | (ch & 1023));
        }
    }
    return str;
}
exports.UTF8ArrayToString = UTF8ArrayToString;
function vConsole(Module, handle) {
    // 打印日志的回调
    // "i":"i32","j":"i64","f":"f32","d":"f64","p":"i32"
    const callback = Module.addFunction(function (data) {
        console.log(UTF8ArrayToString(Module.HEAPU8, data));
    }, 'vi');
    Module._webav_set_log_data_callback(handle, callback);
}
exports.vConsole = vConsole;
const getMobileModel = (userAgent) => {
    try {
        const arr = userAgent.split('Build/');
        const arr1 = arr[0].split(';');
        const model = arr1[arr1.length - 1];
        return model.trim();
    }
    catch (error) {
        return '';
    }
};
exports.getMobileModel = getMobileModel;
const supportWxVersion = (userAgent) => {
    // 微信版本大于 8.0.25
    try {
        const weixinVersion = userAgent.match(/MicroMessenger\/([\d\.]+)/i)[1];
        if (weixinVersion) {
            const wxVersion = weixinVersion.split('.');
            const wxVersion0 = Number(wxVersion[0]);
            const wxVersion1 = Number(wxVersion[1]);
            const wxVersion2 = Number(wxVersion[2]);
            if (wxVersion0 > 8 ||
                (wxVersion0 === 8 && wxVersion1 > 0) ||
                (wxVersion0 === 8 && wxVersion1 === 0 && wxVersion2 > 25)) {
                return true;
            }
        }
        return false;
    }
    catch (error) {
        return false;
    }
};
exports.supportWxVersion = supportWxVersion;
const getMobileSystemParams = userAgent => {
    // 是否编解码加速使用 simd
    let useSimd = false;
    // 是否低于 12.1.4 提示版本过低
    let isLow1214 = false;
    // 低版本绿屏渲染
    let isGreenScreen = false;
    const isIOS = userAgent.indexOf('iPhone') > -1 || userAgent.indexOf('iPad') > -1;
    if ((0, exports.supportWxVersion)(userAgent)) {
        if (isIOS) {
            const m1 = userAgent.match(/iPhone OS .*?(?= )/);
            if (m1 && m1.length > 0) {
                const system = m1[0].split(' ');
                const versions = system[system.length - 1];
                const version = versions.split('_');
                if (Number(version[0]) <= 12 &&
                    Number(version[1]) <= 1 &&
                    (version[2] ? Number(version[2]) < 4 : true)) {
                    isLow1214 = true;
                    alert('你的浏览器不支持访问用户媒体设备，请进行系统升级');
                }
                if (Number(version[0]) <= 12 && Number(version[1]) <= 6) {
                    isGreenScreen = true;
                }
                if (Number(version[0]) > 16 || (Number(version[0]) === 16 && Number(version[1]) >= 4)) {
                    useSimd = true;
                }
            }
        }
        else {
            const model = (0, exports.getMobileModel)(userAgent);
            if (constants_1.supportSimdModels.indexOf(model) > -1) {
                useSimd = true;
            }
        }
    }
    return { useSimd, isLow1214, isGreenScreen, isIOS };
};
exports.getMobileSystemParams = getMobileSystemParams;
const getFormatedValue = pcmBuffer => {
    const data = new Int16Array(pcmBuffer.buffer);
    const float32 = new Float32Array(pcmBuffer.length);
    let i;
    for (i = 0; i < data.length; i++) {
        float32[i] = data[i] / 32768;
    }
    return float32;
};
exports.getFormatedValue = getFormatedValue;
// 访问用户媒体设备的兼容方法
function getUserMedia(constrains, success, error, fail) {
    if (navigator.mediaDevices && navigator.mediaDevices.getUserMedia) {
        // 最新标准 API
        navigator.mediaDevices.getUserMedia(constrains).then(success).catch(error);
    }
    else if (navigator.webkitGetUserMedia) {
        // webkit 内核浏览器
        navigator.webkitGetUserMedia(constrains, success, error);
    }
    else if (navigator.mozGetUserMedia) {
        // Firefox 浏览器
        navigator.mozGetUserMedia(constrains, success, error);
    }
    else if (navigator.getUserMedia) {
        // 旧版 API
        navigator.getUserMedia(constrains, success, error);
    }
    else {
        fail();
        alert('Your browser does not support access to user media devices, please upgrade your system');
    }
}
exports.getUserMedia = getUserMedia;
// 从 web 多媒体接口获取 buffer再执行编解码
function getBufferFromMedia(Module, handle, buffer) {
    if (!buffer) {
        return;
    }
    const newBuffer = new Uint8Array(buffer);
    let pcmCacheBuffer = Module._malloc(newBuffer.length);
    Module.HEAPU8.set(newBuffer, pcmCacheBuffer);
    Module._webav_intercom_encode(handle, pcmCacheBuffer, newBuffer.length);
    pcmCacheBuffer = null;
}
exports.getBufferFromMedia = getBufferFromMedia;
const getAudioData = () => {
    return {
        // 音频数据大小
        size: 0,
        // 音频数据缓存
        buffer: [],
        // 输入采样率
        inputSampleRate: 8000,
        // 输入采样数位
        inputSampleBits: 16,
        // 输出采样率
        outputSampleRate: 8000,
        // 输出采样数位
        outputSampleBits: 16,
        clear: function () {
            this.size = 0;
            this.buffer = [];
        },
        // 输入音频数据
        input: function (data) {
            this.buffer.push(new Float32Array(data));
            this.size += data.length;
        },
        // 合并压缩
        compress: function () {
            // 合并
            const data = new Float32Array(this.size);
            // 偏移量计算
            let offset = 0;
            // 将二维数据转为一维数据
            for (let i = 0; i < this.buffer.length; i++) {
                data.set(this.buffer[i], offset);
                offset += this.buffer[i].length;
            }
            // 压缩
            const getRawDataion = Math.floor(this.inputSampleRate / this.outputSampleRate);
            const length = data.length / getRawDataion;
            const result = new Float32Array(length);
            let index = 0;
            let j = 0;
            while (index < length) {
                result[index] = data[j];
                j += getRawDataion;
                index++;
            }
            return result;
        },
        // 编码为PCM文件
        encodePCM: function () {
            const sampleBits = Math.min(this.inputSampleBits, this.outputSampleBits);
            const bytes = this.compress();
            const dataLength = bytes.length * (sampleBits / 8);
            const buffer = new ArrayBuffer(dataLength);
            const data = new DataView(buffer);
            let offset = 0;
            for (let i = 0; i < bytes.length; i++, offset += 2) {
                const s = Math.max(-1, Math.min(1, bytes[i]));
                data.setInt16(offset, s < 0 ? s * 0x8000 : s * 0x7fff, true);
            }
            return buffer;
        },
    };
};
exports.getAudioData = getAudioData;
// Recorder
function unlockAudioContext(audioCtx) {
    if (audioCtx.state === 'suspended') {
        const events = ['touchstart', 'click'];
        const unlock = function unlock() {
            events.forEach(function (event) {
                document.body.removeEventListener(event, unlock);
            });
            audioCtx.resume();
        };
        events.forEach(function (event) {
            document.body.addEventListener(event, unlock);
        });
    }
}
function createAudioContext() {
    const contextRef = new (window.AudioContext || window.webkitAudioContext)({ sampleRate: 8000 });
    unlockAudioContext(contextRef);
    const gainNode = contextRef.createGain();
    gainNode.gain.value = 2;
    gainNode.connect(contextRef.destination);
    return contextRef;
}
exports.createAudioContext = createAudioContext;
exports.default = {
    base64Decode: exports.base64Decode,
};

};
__mods["constants"]=function(module,exports,require){
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.TYPE_SPEAKER_CLOSE = exports.TYPE_SPEAKER_OPEN = exports.CloseReason = exports.EVENTS = exports.mutationList = exports.supportSimdModels = exports.deviceScale = void 0;
exports.deviceScale = 16 / 9;
exports.supportSimdModels = [
    'M2012K11C',
    '21091116C',
    'LE2120',
    'NOH-AN00',
    'ELS-TN00',
    'ELS-AN00', // 华为p40pro
];
exports.mutationList = {
    original: {
        title: '原声',
        pitch: 0,
        robot: false,
    },
    robot: {
        title: '机器人',
        pitch: 1,
        robot: true,
    },
    man: {
        title: '男声',
        pitch: 0.7,
        robot: false,
    },
    female: {
        title: '女声',
        pitch: 1.5,
        robot: false,
    },
};
exports.EVENTS = {
    // 10 以下为internal实现 请勿使用
    // 获取stream track
    TRACK: '0',
    // 用来交换offer和ice
    MESSAGE: '1',
    // P2P 3.3控制相关信令
    CMD: '2',
    // 10 - 100 是使用者的监听事件 可使用[on]
    // [on] p2p connected
    CONNECTED: '10',
    // [on] p2p DISCONNECTED
    DISCONNECTED: '11',
    // [on] video play
    PLAY: '12',
    // [on] device wake up
    WAKE_UP: '13',
    // [on] device session overflow
    SESSION_OVERFLOW: '14',
    // [on] disconnect msg from mqtt
    DISCONNECTED_FROM_MQTT: '15',
    // 服务器繁忙
    DISCONNECTED_SERVER_BUSY: '10000',
    // [on] error
    ERROR: '16',
    // [on]
    OVERTIME: '17',
    // [on]
    CLOSE: '18',
    // [on] rtc disconnect general event
    RTC_DISCONNECTED: '19',
    // 手动关闭
    MANUAL_CLOSE: '20',
    // 开启对讲失败（通道数已满）
    OPEN_SPEAKER_FAILED: '21',
    // 开启对讲成功
    OPEN_SPEAKER_SUCCESS: '22',
    // 100以上 是使用者触发事件 可使用[emit]
    // [emit] action to play
    VIDEO_PLAY: '100',
    // [emit] action to play
    VIDEO_PAUSE: '101',
    // [emit] open speaker
    OPEN_SPEAKER: '102',
    // [emit] close speaker
    CLOSE_SPEAKER: '103',
    // [emit] switch to SD
    CLARITY_SD: '104',
    // [emit] switch to HD
    CLARITY_HD: '105',
    // 获取配置错误
    CONFIG_ERROR: '1100',
};
var CloseReason;
(function (CloseReason) {
    // 组件销毁 组件内部处理
    CloseReason[CloseReason["DESTROY"] = 900] = "DESTROY";
    // 用户行为触发的close
    CloseReason[CloseReason["USER_ACTION"] = 901] = "USER_ACTION";
    // 超时未连接成功导致的close
    CloseReason[CloseReason["OVERTIME"] = 902] = "OVERTIME";
    // 页面卸载导致的断开
    CloseReason[CloseReason["BEFORE_UNLOAD"] = 903] = "BEFORE_UNLOAD";
    // 重连导致的断开
    CloseReason[CloseReason["RECONNECT"] = 904] = "RECONNECT";
    // 超时未连接成功导致的close-此时还没有设置remoteDescription
    CloseReason[CloseReason["OVERTIME_NOT_OFFER"] = 905] = "OVERTIME_NOT_OFFER";
    // 超时未连接成功导致的close-此时还没有设置iceCandidate
    CloseReason[CloseReason["OVERTIME_NOT_CANDIDATE"] = 906] = "OVERTIME_NOT_CANDIDATE";
    // 设置ice candidate出错
    CloseReason[CloseReason["ADD_ICE_CANDIDATE_ERROR"] = 907] = "ADD_ICE_CANDIDATE_ERROR";
    // 不支持RTC
    CloseReason[CloseReason["NOT_SUPPORT_WEBRTC"] = 908] = "NOT_SUPPORT_WEBRTC";
    // 没有ICE SERVER
    CloseReason[CloseReason["NO_ICE_SERVER"] = 909] = "NO_ICE_SERVER";
    // skill error
    CloseReason[CloseReason["SKILL_ERROR"] = 910] = "SKILL_ERROR";
    // Low Power Device Need LocalKey
    CloseReason[CloseReason["LOW_POWER_ERROR"] = 911] = "LOW_POWER_ERROR";
    // no sound input device
    CloseReason[CloseReason["NO_INPUT_DEVICE"] = 912] = "NO_INPUT_DEVICE";
    // 错误config
    CloseReason[CloseReason["CONFIG_ERROR"] = 913] = "CONFIG_ERROR";
    // 其他原因
    CloseReason[CloseReason["UNKNOWN"] = 999] = "UNKNOWN";
})(CloseReason = exports.CloseReason || (exports.CloseReason = {}));
exports.TYPE_SPEAKER_OPEN = 1;
exports.TYPE_SPEAKER_CLOSE = 0;

};
__mods["webgl"]=function(module,exports,require){
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.WebGLPlayer = void 0;
function Texture(gl) {
    this.gl = gl;
    // 创建纹理图像缓冲区
    this.texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, this.texture);
    // 设置纹理贴图填充方式(纹理贴图像素尺寸大于顶点绘制区域像素尺寸)
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
}
Texture.prototype.bind = function (n, program, name) {
    const { gl } = this;
    gl.activeTexture([gl.TEXTURE0, gl.TEXTURE1, gl.TEXTURE2][n]);
    gl.bindTexture(gl.TEXTURE_2D, this.texture);
    // 纹理缓冲区单元TEXTURE0中的颜色数据传入片元着色器
    gl.uniform1i(gl.getUniformLocation(program, name), n);
};
Texture.prototype.fill = function (width, height, data) {
    const { gl } = this;
    // 绑定纹理缓冲区
    gl.bindTexture(gl.TEXTURE_2D, this.texture);
    // 设置纹素格式，jpg格式对应gl.RGB
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.LUMINANCE, width, height, 0, gl.LUMINANCE, gl.UNSIGNED_BYTE, data);
};
function WebGLPlayer(canvas, options) {
    this.canvas = canvas;
    this.gl = canvas.getContext('webgl') || canvas.getContext('experimental-webgl');
    if (!this.gl) {
        alert('无法初始化WebGL，你的浏览器、操作系统或硬件等可能不支持WebGL。');
        return;
    }
    this.initGL(options);
}
exports.WebGLPlayer = WebGLPlayer;
WebGLPlayer.prototype.initGL = function (options) {
    const { angle } = options;
    if (!this.gl) {
        console.log('[ER] WebGL not supported.');
        return;
    }
    const { gl } = this;
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    const program = gl.createProgram();
    // 顶点着色器 定义了顶点的渲染位置和点的渲染像素大小
    const vertexShaderSource = [
        'attribute highp vec4 aVertexPosition;',
        'attribute vec2 aTextureCoord;',
        'varying highp vec2 vTextureCoord;',
        'void main(void) {',
        ' gl_Position = aVertexPosition;',
        ' vTextureCoord = aTextureCoord;',
        '}',
    ].join('\n');
    // 创建顶点着色器对象
    const vertexShader = gl.createShader(gl.VERTEX_SHADER);
    // 引入顶点源代码
    gl.shaderSource(vertexShader, vertexShaderSource);
    // 编译顶点
    gl.compileShader(vertexShader);
    // 片元着色器 定义了点的渲染结果像素的颜色值
    const fragmentShaderSource = [
        'precision highp float;',
        'varying lowp vec2 vTextureCoord;',
        'uniform sampler2D YTexture;',
        'uniform sampler2D UTexture;',
        'uniform sampler2D VTexture;',
        'const mat4 YUV2RGB = mat4',
        '(',
        ' 1.1643828125, 0, 1.59602734375, -.87078515625,',
        ' 1.1643828125, -.39176171875, -.81296875, .52959375,',
        ' 1.1643828125, 2.017234375, 0, -1.081390625,',
        ' 0, 0, 0, 1',
        ');',
        'void main(void) {',
        ' gl_FragColor = vec4( texture2D(YTexture, vTextureCoord).x, texture2D(UTexture, vTextureCoord).x, texture2D(VTexture, vTextureCoord).x, 1) * YUV2RGB;',
        '}',
    ].join('\n');
    const fragmentShader = gl.createShader(gl.FRAGMENT_SHADER);
    gl.shaderSource(fragmentShader, fragmentShaderSource);
    gl.compileShader(fragmentShader);
    // 附着顶点着色器和片元着色器到program
    gl.attachShader(program, vertexShader);
    gl.attachShader(program, fragmentShader);
    // 链接program
    gl.linkProgram(program);
    // 使用program
    gl.useProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
        console.log('[ER] Shader link failed.');
    }
    // 获取顶点着色器的位置变量aVertexPosition
    const vertexPositionAttribute = gl.getAttribLocation(program, 'aVertexPosition');
    // 允许数据传递
    gl.enableVertexAttribArray(vertexPositionAttribute);
    // 获取顶点着色器的位置变量aTextureCoord
    const textureCoordAttribute = gl.getAttribLocation(program, 'aTextureCoord');
    gl.enableVertexAttribArray(textureCoordAttribute);
    const verticesBuffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, verticesBuffer);
    let floatArray = new Float32Array([
        1.0, 1.0, 0.0, -1.0, 1.0, 0.0, 1.0, -1.0, 0.0, -1.0, -1.0, 0.0,
    ]);
    if (angle === 90) {
        floatArray = new Float32Array([1.0, -1.0, 0.0, 1.0, 1.0, 0.0, -1.0, -1.0, 0.0, -1.0, 1.0, 0.0]);
    }
    else if (angle === 180) {
        floatArray = new Float32Array([-1.0, -1.0, 0.0, 1.0, -1.0, 0.0, -1.0, 1.0, 0.0, 1.0, 1.0, 0.0]);
    }
    else if (angle === 270) {
        floatArray = new Float32Array([-1.0, 1.0, 0.0, -1.0, -1.0, 0.0, 1.0, 1.0, 0.0, 1.0, -1.0, 0.0]);
    }
    gl.bufferData(gl.ARRAY_BUFFER, floatArray, gl.STATIC_DRAW);
    gl.vertexAttribPointer(vertexPositionAttribute, 3, gl.FLOAT, false, 0, 0);
    const texCoordBuffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, texCoordBuffer);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 1.0]), gl.STATIC_DRAW);
    gl.vertexAttribPointer(textureCoordAttribute, 2, gl.FLOAT, false, 0, 0);
    gl.y = new Texture(gl);
    gl.u = new Texture(gl);
    gl.v = new Texture(gl);
    gl.y.bind(0, program, 'YTexture');
    gl.u.bind(1, program, 'UTexture');
    gl.v.bind(2, program, 'VTexture');
};
WebGLPlayer.prototype.renderFrame = function (videoFrame, // 帧数据，字节数组
width, // 图像宽度
height, // 图像高度
uOffset, // u分量在videoFrame数组中的起始位置，如果你不理解，传width*height即可 (吐槽一下，原作者uOffset和vOffset 这两个变量取的名字很容易让人误解，按照我的理解，应该取名为yLength和uLength分别表示y分量的长度和u分量的长度，v分量的长度和u分量的长度是一致的)
vOffset // v分量的长度,如果你不理解，传width*height/4即可
) {
    if (!this.gl) {
        console.log('[ER] Render frame failed due to WebGL not supported.');
        return;
    }
    const { gl } = this;
    gl.viewport(0, 0, gl.canvas.width, gl.canvas.height);
    gl.clearColor(0.0, 0.0, 0.0, 0.0);
    gl.clear(gl.COLOR_BUFFER_BIT);
    gl.y.fill(width, height, videoFrame.subarray(0, uOffset));
    gl.u.fill(width >> 1, height >> 1, videoFrame.subarray(uOffset, uOffset + vOffset));
    gl.v.fill(width >> 1, height >> 1, videoFrame.subarray(uOffset + vOffset, videoFrame.length));
    gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
};
WebGLPlayer.prototype.fullscreen = function () {
    const { canvas } = this;
    if (canvas.RequestFullScreen) {
        canvas.RequestFullScreen();
    }
    else if (canvas.webkitRequestFullScreen) {
        canvas.webkitRequestFullScreen();
    }
    else if (canvas.mozRequestFullScreen) {
        canvas.mozRequestFullScreen();
    }
    else if (canvas.msRequestFullscreen) {
        canvas.msRequestFullscreen();
    }
    else {
        alert("This browser doesn't supporter fullscreen");
    }
};
WebGLPlayer.prototype.exitfullscreen = function () {
    if (document.exitFullscreen) {
        document.exitFullscreen();
    }
    else if (document.webkitExitFullscreen) {
        document.webkitExitFullscreen();
    }
    else if (document.mozCancelFullScreen) {
        document.mozCancelFullScreen();
    }
    else if (document.msExitFullscreen) {
        document.msExitFullscreen();
    }
    else {
        alert("Exit fullscreen doesn't work");
    }
};

};
__mods["pcmPlayer"]=function(module,exports,require){
"use strict";
Object.defineProperty(exports, "__esModule", { value: true });
exports.PCMPlayer = void 0;
function PCMPlayer(option) {
    this.init(option);
}
exports.PCMPlayer = PCMPlayer;
PCMPlayer.prototype.init = function (option) {
    const defaults = {
        encoding: '16bitInt',
        channels: 1,
        sampleRate: 8000,
        flushingTime: 10, // pcm数据刷新间隔
    };
    this.option = Object.assign({}, defaults, option);
    this.samples = new Float32Array();
    this.flush = this.flush.bind(this);
    this.interval = setInterval(this.flush, this.option.flushingTime);
    this.maxValue = this.getMaxValue();
    this.typedArray = this.getTypedArray();
    this.createContext();
};
PCMPlayer.prototype.getMaxValue = function () {
    const encodings = {
        '8bitInt': 128,
        '16bitInt': 32768,
        '32bitInt': 2147483648,
        '32bitFloat': 1,
    };
    return encodings[this.option.encoding] ? encodings[this.option.encoding] : encodings['16bitInt'];
};
PCMPlayer.prototype.getTypedArray = function () {
    const typedArrays = {
        '8bitInt': Int8Array,
        '16bitInt': Int16Array,
        '32bitInt': Int32Array,
        '32bitFloat': Float32Array,
    };
    return typedArrays[this.option.encoding]
        ? typedArrays[this.option.encoding]
        : typedArrays['16bitInt'];
};
function unlockAudioContext(audioCtx, node) {
    if (audioCtx.state === 'suspended') {
        const events = ['touchstart', 'click', 'load'];
        const unlock = function unlock() {
            events.forEach(function (event) {
                node.startTime = node.audioCtx.currentTime;
                document.body.removeEventListener(event, unlock);
            });
            audioCtx.resume();
        };
        events.forEach(function (event) {
            document.body.addEventListener(event, unlock);
        });
    }
}
PCMPlayer.prototype.createContext = function () {
    this.audioCtx = new (window.AudioContext || window.webkitAudioContext)();
    unlockAudioContext(this.audioCtx, this);
    this.gainNode = this.audioCtx.createGain();
    this.gainNode.gain.value = 2;
    this.gainNode.connect(this.audioCtx.destination);
    this.startTime = this.audioCtx.currentTime;
};
PCMPlayer.prototype.isTypedArray = function (data) {
    return data.byteLength && data.buffer && data.buffer.constructor === ArrayBuffer;
};
// 播放原始pcm裸数据
PCMPlayer.prototype.feed = function (data) {
    if (!this.isTypedArray(data))
        return;
    data = this.getFormatedValue(data);
    const tmp = new Float32Array(this.samples.length + data.length);
    tmp.set(this.samples, 0);
    tmp.set(data, this.samples.length);
    this.samples = tmp;
};
// 格式化
PCMPlayer.prototype.getFormatedValue = function (array) {
    const data = new this.typedArray(array.buffer);
    const float32 = new Float32Array(data.length);
    let i;
    for (i = 0; i < data.length; i++) {
        float32[i] = data[i] / this.maxValue;
    }
    return float32;
};
// 控制播放器音量
PCMPlayer.prototype.volume = function (volume) {
    this.gainNode.gain.value = volume;
};
// 销毁播放器实例
PCMPlayer.prototype.destroy = function () {
    if (this.interval) {
        clearInterval(this.interval);
    }
    this.samples = null;
    this.audioCtx.close();
    this.audioCtx = null;
};
PCMPlayer.prototype.flush = function () {
    if (!this.samples.length)
        return;
    const bufferSource = this.audioCtx.createBufferSource();
    const length = this.samples.length / this.option.channels;
    const audioBuffer = this.audioCtx.createBuffer(this.option.channels, length, this.option.sampleRate);
    let audioData;
    let channel;
    let offset;
    let i;
    let decrement;
    for (channel = 0; channel < this.option.channels; channel++) {
        audioData = audioBuffer.getChannelData(channel);
        offset = channel;
        decrement = 30;
        for (i = 0; i < length; i++) {
            audioData[i] = this.samples[offset];
            // fadein
            if (i < 30) {
                audioData[i] = (audioData[i] * i) / 30;
            }
            // fadeout
            if (i >= length - 31) {
                audioData[i] = (audioData[i] * decrement--) / 30;
            }
            offset += this.option.channels;
        }
    }
    if (this.startTime < this.audioCtx.currentTime) {
        this.startTime = this.audioCtx.currentTime;
    }
    bufferSource.buffer = audioBuffer;
    bufferSource.connect(this.gainNode);
    bufferSource.start(this.startTime);
    this.startTime += audioBuffer.duration;
    this.samples = new Float32Array();
};

};
__mods["libwebav"]=function(module,exports,require){
"use strict";
// @ts-nocheck
var __awaiter = (this && this.__awaiter) || function (thisArg, _arguments, P, generator) {
    function adopt(value) { return value instanceof P ? value : new P(function (resolve) { resolve(value); }); }
    return new (P || (P = Promise))(function (resolve, reject) {
        function fulfilled(value) { try { step(generator.next(value)); } catch (e) { reject(e); } }
        function rejected(value) { try { step(generator["throw"](value)); } catch (e) { reject(e); } }
        function step(result) { result.done ? resolve(result.value) : adopt(result.value).then(fulfilled, rejected); }
        step((generator = generator.apply(thisArg, _arguments || [])).next());
    });
};
Object.defineProperty(exports, "__esModule", { value: true });
const Module = (() => {
    const assetPrefix = decodeURIComponent('https%3A%2F%2Fstatic1.tuyacn.com%2Fstatic%2Fminiprogram-vedio%2F_next%2Fstatic%2Fwasm');
    const _scriptDir = `${assetPrefix}/libwebav2.wasm`;
    return function (moduleArg = {}) {
        return __awaiter(this, arguments, void 0, function* () {
            const Module = moduleArg;
            let readyPromiseResolve;
            let readyPromiseReject;
            Module.ready = new Promise((resolve, reject) => {
                readyPromiseResolve = resolve;
                readyPromiseReject = reject;
            });
            [
                '_webav_init',
                '_webav_uninit',
                '_webav_set_log_data_callback',
                '_webav_set_video_data_callback',
                '_webav_set_audio_data_callback',
                '_webav_intercom_set_audio_callback',
                '_webav_push_rtp_data',
                '_webav_push_video_data',
                '_webav_set_decrypt_key',
                '_webav_set_cloud_decrypt_key',
                '_webav_start_split_cloud_data',
                '_webav_stop_split_cloud_data',
                '_webav_set_cloud_video_callback',
                '_webav_local_file_start',
                '_webav_local_file_stop',
                '_webav_local_file_get_frame',
                '_webav_local_file_get_duration',
                '_webav_intercom_init',
                '_webav_intercom_release',
                '_webav_set_degree',
                '_webav_intercom_set_encode_params',
                '_webav_intercom_set_encode_aes_key',
                '_webav_intercom_set_encode_aes_iv',
                '_webav_intercom_enable_audio_effect',
                '_webav_intercom_set_audio_effect',
                '_webav_intercom_encode',
                '_webav_intercom_rtp_decode',
                '_webav_intercom_set_rtp_decode_aes_key',
                '_webav_intercom_enable_aec',
                '_malloc',
                '_free',
                '_memory',
                '_ff_h264_cabac_tables',
                '___indirect_function_table',
                '_fflush',
                'onRuntimeInitialized',
            ].forEach(prop => {
                if (!Object.getOwnPropertyDescriptor(Module.ready, prop)) {
                    Object.defineProperty(Module.ready, prop, {
                        get: () => abort('You are getting ' +
                            prop +
                            ' on the Promise object, instead of the instance. Use .then() to get called back with the instance, see the MODULARIZE docs in src/settings.js'),
                        set: () => abort('You are setting ' +
                            prop +
                            ' on the Promise object, instead of the instance. Use .then() to get called back with the instance, see the MODULARIZE docs in src/settings.js'),
                    });
                }
            });
            let moduleOverrides = Object.assign({}, Module);
            let arguments_ = [];
            let thisProgram = './this.program';
            let quit_ = (status, toThrow) => {
                throw toThrow;
            };
            const ENVIRONMENT_IS_WEB = typeof window === 'object';
            const ENVIRONMENT_IS_WORKER = typeof importScripts === 'function';
            const ENVIRONMENT_IS_NODE = typeof process === 'object' &&
                typeof process.versions === 'object' &&
                typeof process.versions.node === 'string';
            const ENVIRONMENT_IS_SHELL = !ENVIRONMENT_IS_WEB && !ENVIRONMENT_IS_NODE && !ENVIRONMENT_IS_WORKER;
            if (Module.ENVIRONMENT) {
                throw new Error('Module.ENVIRONMENT has been deprecated. To force the environment, use the ENVIRONMENT compile-time option (for example, -sENVIRONMENT=web or -sENVIRONMENT=node)');
            }
            let scriptDirectory = '';
            function locateFile(path) {
                if (Module.locateFile) {
                    return Module.locateFile(path, scriptDirectory);
                }
                return scriptDirectory + path;
            }
            let read_;
            let readAsync;
            let readBinary;
            let setWindowTitle;
            if (ENVIRONMENT_IS_NODE) {
                if (typeof process === 'undefined' || !process.release || process.release.name !== 'node')
                    throw new Error('not compiled for this environment (did you build to HTML and try to run it not on the web, or set ENVIRONMENT to something - like node - and run it someplace else - like on the web?)');
                const nodeVersion = process.versions.node;
                let numericVersion = nodeVersion.split('.').slice(0, 3);
                numericVersion =
                    numericVersion[0] * 1e4 + numericVersion[1] * 100 + numericVersion[2].split('-')[0] * 1;
                if (numericVersion < 16e4) {
                    throw new Error('This emscripten-generated code requires node v16.0.0 (detected v' + nodeVersion + ')');
                }
                // const { createRequire: createRequire } = await import('module');
                // var require = createRequire(import.meta.url);
                var fs = require('fs');
                const nodePath = require('path');
                if (ENVIRONMENT_IS_WORKER) {
                    scriptDirectory = nodePath.dirname(scriptDirectory) + '/';
                }
                else {
                    scriptDirectory = _scriptDir;
                }
                read_ = (filename, binary) => {
                    filename = isFileURI(filename) ? new URL(filename) : nodePath.normalize(filename);
                    return fs.readFileSync(filename, binary ? undefined : 'utf8');
                };
                readBinary = filename => {
                    let ret = read_(filename, true);
                    if (!ret.buffer) {
                        ret = new Uint8Array(ret);
                    }
                    assert(ret.buffer);
                    return ret;
                };
                readAsync = (filename, onload, onerror, binary = true) => {
                    filename = isFileURI(filename) ? new URL(filename) : nodePath.normalize(filename);
                    fs.readFile(filename, binary ? undefined : 'utf8', (err, data) => {
                        if (err)
                            onerror(err);
                        else
                            onload(binary ? data.buffer : data);
                    });
                };
                if (!Module.thisProgram && process.argv.length > 1) {
                    thisProgram = process.argv[1].replace(/\\/g, '/');
                }
                arguments_ = process.argv.slice(2);
                quit_ = (status, toThrow) => {
                    process.exitCode = status;
                    throw toThrow;
                };
                Module.inspect = () => '[Emscripten Module object]';
            }
            else if (ENVIRONMENT_IS_SHELL) {
                if ((typeof process === 'object' && typeof require === 'function') ||
                    typeof window === 'object' ||
                    typeof importScripts === 'function')
                    throw new Error('not compiled for this environment (did you build to HTML and try to run it not on the web, or set ENVIRONMENT to something - like node - and run it someplace else - like on the web?)');
                if (typeof read !== 'undefined') {
                    read_ = read;
                }
                readBinary = f => {
                    if (typeof readbuffer === 'function') {
                        return new Uint8Array(readbuffer(f));
                    }
                    const data = read(f, 'binary');
                    assert(typeof data === 'object');
                    return data;
                };
                readAsync = (f, onload, onerror) => {
                    setTimeout(() => onload(readBinary(f)));
                };
                if (typeof clearTimeout === 'undefined') {
                    globalThis.clearTimeout = id => { };
                }
                if (typeof setTimeout === 'undefined') {
                    globalThis.setTimeout = f => (typeof f === 'function' ? f() : abort());
                }
                if (typeof scriptArgs !== 'undefined') {
                    arguments_ = scriptArgs;
                }
                else if (typeof arguments !== 'undefined') {
                    arguments_ = arguments;
                }
                if (typeof quit === 'function') {
                    quit_ = (status, toThrow) => {
                        setTimeout(() => {
                            if (!(toThrow instanceof ExitStatus)) {
                                let toLog = toThrow;
                                if (toThrow && typeof toThrow === 'object' && toThrow.stack) {
                                    toLog = [toThrow, toThrow.stack];
                                }
                                err(`exiting due to exception: ${toLog}`);
                            }
                            quit(status);
                        });
                        throw toThrow;
                    };
                }
                if (typeof print !== 'undefined') {
                    if (typeof console === 'undefined')
                        console = {};
                    console.log = print;
                    console.warn = console.error = typeof printErr !== 'undefined' ? printErr : print;
                }
            }
            else if (ENVIRONMENT_IS_WEB || ENVIRONMENT_IS_WORKER) {
                if (ENVIRONMENT_IS_WORKER) {
                    scriptDirectory = self.location.href;
                }
                else if (typeof document !== 'undefined' && document.currentScript) {
                    scriptDirectory = document.currentScript.src;
                }
                if (_scriptDir) {
                    scriptDirectory = _scriptDir;
                }
                if (scriptDirectory.indexOf('blob:') !== 0) {
                    scriptDirectory = scriptDirectory.substr(0, scriptDirectory.replace(/[?#].*/, '').lastIndexOf('/') + 1);
                }
                else {
                    scriptDirectory = '';
                }
                if (!(typeof window === 'object' || typeof importScripts === 'function'))
                    throw new Error('not compiled for this environment (did you build to HTML and try to run it not on the web, or set ENVIRONMENT to something - like node - and run it someplace else - like on the web?)');
                {
                    read_ = url => {
                        const xhr = new XMLHttpRequest();
                        xhr.open('GET', url, false);
                        xhr.send(null);
                        return xhr.responseText;
                    };
                    if (ENVIRONMENT_IS_WORKER) {
                        readBinary = url => {
                            const xhr = new XMLHttpRequest();
                            xhr.open('GET', url, false);
                            xhr.responseType = 'arraybuffer';
                            xhr.send(null);
                            return new Uint8Array(xhr.response);
                        };
                    }
                    readAsync = (url, onload, onerror) => {
                        const xhr = new XMLHttpRequest();
                        xhr.open('GET', url, true);
                        xhr.responseType = 'arraybuffer';
                        xhr.onload = () => {
                            if (xhr.status == 200 || (xhr.status == 0 && xhr.response)) {
                                onload(xhr.response);
                                return;
                            }
                            onerror();
                        };
                        xhr.onerror = onerror;
                        xhr.send(null);
                    };
                }
                setWindowTitle = title => (document.title = title);
            }
            else {
                throw new Error('environment detection error');
            }
            const out = Module.print || console.log.bind(console);
            var err = Module.printErr || console.error.bind(console);
            Object.assign(Module, moduleOverrides);
            moduleOverrides = null;
            checkIncomingModuleAPI();
            if (Module.arguments)
                arguments_ = Module.arguments;
            legacyModuleProp('arguments', 'arguments_');
            if (Module.thisProgram)
                thisProgram = Module.thisProgram;
            legacyModuleProp('thisProgram', 'thisProgram');
            if (Module.quit)
                quit_ = Module.quit;
            legacyModuleProp('quit', 'quit_');
            assert(typeof Module.memoryInitializerPrefixURL === 'undefined', 'Module.memoryInitializerPrefixURL option was removed, use Module.locateFile instead');
            assert(typeof Module.pthreadMainPrefixURL === 'undefined', 'Module.pthreadMainPrefixURL option was removed, use Module.locateFile instead');
            assert(typeof Module.cdInitializerPrefixURL === 'undefined', 'Module.cdInitializerPrefixURL option was removed, use Module.locateFile instead');
            assert(typeof Module.filePackagePrefixURL === 'undefined', 'Module.filePackagePrefixURL option was removed, use Module.locateFile instead');
            assert(typeof Module.read === 'undefined', 'Module.read option was removed (modify read_ in JS)');
            assert(typeof Module.readAsync === 'undefined', 'Module.readAsync option was removed (modify readAsync in JS)');
            assert(typeof Module.readBinary === 'undefined', 'Module.readBinary option was removed (modify readBinary in JS)');
            assert(typeof Module.setWindowTitle === 'undefined', 'Module.setWindowTitle option was removed (modify setWindowTitle in JS)');
            assert(typeof Module.TOTAL_MEMORY === 'undefined', 'Module.TOTAL_MEMORY has been renamed Module.INITIAL_MEMORY');
            legacyModuleProp('asm', 'wasmExports');
            legacyModuleProp('read', 'read_');
            legacyModuleProp('readAsync', 'readAsync');
            legacyModuleProp('readBinary', 'readBinary');
            legacyModuleProp('setWindowTitle', 'setWindowTitle');
            assert(!ENVIRONMENT_IS_SHELL, "shell environment detected but not enabled at build time.  Add 'shell' to `-sENVIRONMENT` to enable.");
            let wasmBinary;
            if (Module.wasmBinary)
                wasmBinary = Module.wasmBinary;
            legacyModuleProp('wasmBinary', 'wasmBinary');
            const noExitRuntime = Module.noExitRuntime || true;
            legacyModuleProp('noExitRuntime', 'noExitRuntime');
            if (typeof WebAssembly !== 'object') {
                abort('no native wasm support detected');
            }
            let wasmMemory;
            let wasmExports;
            let ABORT = false;
            let EXITSTATUS;
            function assert(condition, text) {
                if (!condition) {
                    abort('Assertion failed' + (text ? ': ' + text : ''));
                }
            }
            let HEAP8;
            let HEAPU8;
            let HEAP16;
            let HEAPU16;
            let HEAP32;
            let HEAPU32;
            let HEAPF32;
            let HEAPF64;
            function updateMemoryViews() {
                const b = wasmMemory.buffer;
                Module.HEAP8 = HEAP8 = new Int8Array(b);
                Module.HEAP16 = HEAP16 = new Int16Array(b);
                Module.HEAP32 = HEAP32 = new Int32Array(b);
                Module.HEAPU8 = HEAPU8 = new Uint8Array(b);
                Module.HEAPU16 = HEAPU16 = new Uint16Array(b);
                Module.HEAPU32 = HEAPU32 = new Uint32Array(b);
                Module.HEAPF32 = HEAPF32 = new Float32Array(b);
                Module.HEAPF64 = HEAPF64 = new Float64Array(b);
            }
            assert(!Module.STACK_SIZE, 'STACK_SIZE can no longer be set at runtime.  Use -sSTACK_SIZE at link time');
            assert(typeof Int32Array !== 'undefined' &&
                typeof Float64Array !== 'undefined' &&
                Int32Array.prototype.subarray != undefined &&
                Int32Array.prototype.set != undefined, 'JS engine does not provide full typed array support');
            assert(!Module.wasmMemory, 'Use of `wasmMemory` detected.  Use -sIMPORTED_MEMORY to define wasmMemory externally');
            assert(!Module.INITIAL_MEMORY, 'Detected runtime INITIAL_MEMORY setting.  Use -sIMPORTED_MEMORY to define wasmMemory dynamically');
            let wasmTable;
            function writeStackCookie() {
                let max = _emscripten_stack_get_end();
                assert((max & 3) == 0);
                if (max == 0) {
                    max += 4;
                }
                HEAPU32[max >> 2] = 34821223;
                HEAPU32[(max + 4) >> 2] = 2310721022;
                HEAPU32[0 >> 2] = 1668509029;
            }
            function checkStackCookie() {
                if (ABORT)
                    return;
                let max = _emscripten_stack_get_end();
                if (max == 0) {
                    max += 4;
                }
                const cookie1 = HEAPU32[max >> 2];
                const cookie2 = HEAPU32[(max + 4) >> 2];
                if (cookie1 != 34821223 || cookie2 != 2310721022) {
                    abort(`Stack overflow! Stack cookie has been overwritten at ${ptrToString(max)}, expected hex dwords 0x89BACDFE and 0x2135467, but received ${ptrToString(cookie2)} ${ptrToString(cookie1)}`);
                }
                if (HEAPU32[0 >> 2] != 1668509029) {
                    abort('Runtime error: The application has corrupted its heap memory area (address zero)!');
                }
            }
            (function () {
                const h16 = new Int16Array(1);
                const h8 = new Int8Array(h16.buffer);
                h16[0] = 25459;
                if (h8[0] !== 115 || h8[1] !== 99)
                    throw 'Runtime error: expected the system to be little-endian! (Run with -sSUPPORT_BIG_ENDIAN to bypass)';
            })();
            const __ATPRERUN__ = [];
            const __ATINIT__ = [];
            const __ATPOSTRUN__ = [];
            let runtimeInitialized = false;
            const runtimeKeepaliveCounter = 0;
            function preRun() {
                if (Module.preRun) {
                    if (typeof Module.preRun === 'function')
                        Module.preRun = [Module.preRun];
                    while (Module.preRun.length) {
                        addOnPreRun(Module.preRun.shift());
                    }
                }
                callRuntimeCallbacks(__ATPRERUN__);
            }
            function initRuntime() {
                assert(!runtimeInitialized);
                runtimeInitialized = true;
                checkStackCookie();
                if (!Module.noFSInit && !FS.init.initialized)
                    FS.init();
                FS.ignorePermissions = false;
                TTY.init();
                callRuntimeCallbacks(__ATINIT__);
            }
            function postRun() {
                checkStackCookie();
                if (Module.postRun) {
                    if (typeof Module.postRun === 'function')
                        Module.postRun = [Module.postRun];
                    while (Module.postRun.length) {
                        addOnPostRun(Module.postRun.shift());
                    }
                }
                callRuntimeCallbacks(__ATPOSTRUN__);
            }
            function addOnPreRun(cb) {
                __ATPRERUN__.unshift(cb);
            }
            function addOnInit(cb) {
                __ATINIT__.unshift(cb);
            }
            function addOnPostRun(cb) {
                __ATPOSTRUN__.unshift(cb);
            }
            assert(Math.imul, 'This browser does not support Math.imul(), build with LEGACY_VM_SUPPORT or POLYFILL_OLD_MATH_FUNCTIONS to add in a polyfill');
            assert(Math.fround, 'This browser does not support Math.fround(), build with LEGACY_VM_SUPPORT or POLYFILL_OLD_MATH_FUNCTIONS to add in a polyfill');
            assert(Math.clz32, 'This browser does not support Math.clz32(), build with LEGACY_VM_SUPPORT or POLYFILL_OLD_MATH_FUNCTIONS to add in a polyfill');
            assert(Math.trunc, 'This browser does not support Math.trunc(), build with LEGACY_VM_SUPPORT or POLYFILL_OLD_MATH_FUNCTIONS to add in a polyfill');
            let runDependencies = 0;
            let runDependencyWatcher = null;
            let dependenciesFulfilled = null;
            const runDependencyTracking = {};
            function getUniqueRunDependency(id) {
                const orig = id;
                while (1) {
                    if (!runDependencyTracking[id])
                        return id;
                    id = orig + Math.random();
                }
            }
            function addRunDependency(id) {
                runDependencies++;
                if (Module.monitorRunDependencies) {
                    Module.monitorRunDependencies(runDependencies);
                }
                if (id) {
                    assert(!runDependencyTracking[id]);
                    runDependencyTracking[id] = 1;
                    if (runDependencyWatcher === null && typeof setInterval !== 'undefined') {
                        runDependencyWatcher = setInterval(() => {
                            if (ABORT) {
                                clearInterval(runDependencyWatcher);
                                runDependencyWatcher = null;
                                return;
                            }
                            let shown = false;
                            for (const dep in runDependencyTracking) {
                                if (!shown) {
                                    shown = true;
                                    err('still waiting on run dependencies:');
                                }
                                err('dependency: ' + dep);
                            }
                            if (shown) {
                                err('(end of list)');
                            }
                        }, 1e4);
                    }
                }
                else {
                    err('warning: run dependency added without ID');
                }
            }
            function removeRunDependency(id) {
                runDependencies--;
                if (Module.monitorRunDependencies) {
                    Module.monitorRunDependencies(runDependencies);
                }
                if (id) {
                    assert(runDependencyTracking[id]);
                    delete runDependencyTracking[id];
                }
                else {
                    err('warning: run dependency removed without ID');
                }
                if (runDependencies == 0) {
                    if (runDependencyWatcher !== null) {
                        clearInterval(runDependencyWatcher);
                        runDependencyWatcher = null;
                    }
                    if (dependenciesFulfilled) {
                        const callback = dependenciesFulfilled;
                        dependenciesFulfilled = null;
                        callback();
                    }
                }
            }
            function abort(what) {
                if (Module.onAbort) {
                    Module.onAbort(what);
                }
                what = 'Aborted(' + what + ')';
                err(what);
                ABORT = true;
                EXITSTATUS = 1;
                const e = new WebAssembly.RuntimeError(what);
                readyPromiseReject(e);
                throw e;
            }
            const dataURIPrefix = 'data:application/octet-stream;base64,';
            function isDataURI(filename) {
                return filename.startsWith(dataURIPrefix);
            }
            function isFileURI(filename) {
                return filename.startsWith('file://');
            }
            function createExportWrapper(name) {
                return function () {
                    assert(runtimeInitialized, `native function \`${name}\` called before runtime initialization`);
                    const f = wasmExports[name];
                    assert(f, `exported native function \`${name}\` not found`);
                    return f.apply(null, arguments);
                };
            }
            let wasmBinaryFile;
            if (Module.locateFile) {
                wasmBinaryFile = _scriptDir;
                if (!isDataURI(wasmBinaryFile)) {
                    wasmBinaryFile = locateFile(wasmBinaryFile);
                }
            }
            else {
                wasmBinaryFile = _scriptDir;
            }
            function getBinarySync(file) {
                if (file == wasmBinaryFile && wasmBinary) {
                    return new Uint8Array(wasmBinary);
                }
                if (readBinary) {
                    return readBinary(file);
                }
                throw 'both async and sync fetching of the wasm failed';
            }
            function getBinaryPromise(binaryFile) {
                if (!wasmBinary && (ENVIRONMENT_IS_WEB || ENVIRONMENT_IS_WORKER)) {
                    if (typeof fetch === 'function' && !isFileURI(binaryFile)) {
                        return fetch(binaryFile, { credentials: 'same-origin' })
                            .then(response => {
                            if (!response.ok) {
                                throw "failed to load wasm binary file at '" + binaryFile + "'";
                            }
                            return response.arrayBuffer();
                        })
                            .catch(() => getBinarySync(binaryFile));
                    }
                    if (readAsync) {
                        return new Promise((resolve, reject) => {
                            readAsync(binaryFile, response => resolve(new Uint8Array(response)), reject);
                        });
                    }
                }
                return Promise.resolve().then(() => getBinarySync(binaryFile));
            }
            function instantiateArrayBuffer(binaryFile, imports, receiver) {
                return getBinaryPromise(binaryFile)
                    .then(binary => WebAssembly.instantiate(binary, imports))
                    .then(instance => instance)
                    .then(receiver, reason => {
                    err('failed to asynchronously prepare wasm: ' + reason);
                    if (isFileURI(wasmBinaryFile)) {
                        err('warning: Loading from a file URI (' +
                            wasmBinaryFile +
                            ') is not supported in most browsers. See https://emscripten.org/docs/getting_started/FAQ.html#how-do-i-run-a-local-webserver-for-testing-why-does-my-program-stall-in-downloading-or-preparing');
                    }
                    abort(reason);
                });
            }
            function instantiateAsync(binary, binaryFile, imports, callback) {
                if (!binary &&
                    typeof WebAssembly.instantiateStreaming === 'function' &&
                    !isDataURI(binaryFile) &&
                    !isFileURI(binaryFile) &&
                    !ENVIRONMENT_IS_NODE &&
                    typeof fetch === 'function') {
                    return fetch(binaryFile, { credentials: 'same-origin' }).then(response => {
                        const result = WebAssembly.instantiateStreaming(response, imports);
                        return result.then(callback, function (reason) {
                            err('wasm streaming compile failed: ' + reason);
                            err('falling back to ArrayBuffer instantiation');
                            return instantiateArrayBuffer(binaryFile, imports, callback);
                        });
                    });
                }
                return instantiateArrayBuffer(binaryFile, imports, callback);
            }
            function createWasm() {
                const info = { env: wasmImports, wasi_snapshot_preview1: wasmImports };
                function receiveInstance(instance, module) {
                    const { exports } = instance;
                    wasmExports = exports;
                    wasmMemory = wasmExports.memory;
                    assert(wasmMemory, 'memory not found in wasm exports');
                    updateMemoryViews();
                    wasmTable = wasmExports.__indirect_function_table;
                    assert(wasmTable, 'table not found in wasm exports');
                    addOnInit(wasmExports.__wasm_call_ctors);
                    removeRunDependency('wasm-instantiate');
                    return exports;
                }
                addRunDependency('wasm-instantiate');
                let trueModule = Module;
                function receiveInstantiationResult(result) {
                    assert(Module === trueModule, 'the Module object should not be replaced during async compilation - perhaps the order of HTML elements is wrong?');
                    trueModule = null;
                    receiveInstance(result.instance);
                }
                if (Module.instantiateWasm) {
                    try {
                        return Module.instantiateWasm(info, receiveInstance);
                    }
                    catch (e) {
                        err('Module.instantiateWasm callback failed with error: ' + e);
                        readyPromiseReject(e);
                    }
                }
                instantiateAsync(wasmBinary, wasmBinaryFile, info, receiveInstantiationResult).catch(readyPromiseReject);
                return {};
            }
            let tempDouble;
            let tempI64;
            function legacyModuleProp(prop, newName, incomming = true) {
                if (!Object.getOwnPropertyDescriptor(Module, prop)) {
                    Object.defineProperty(Module, prop, {
                        configurable: true,
                        get() {
                            const extra = incomming
                                ? ' (the initial value can be provided on Module, but after startup the value is only looked for on a local variable of that name)'
                                : '';
                            abort(`\`Module.${prop}\` has been replaced by \`${newName}\`` + extra);
                        },
                    });
                }
            }
            function ignoredModuleProp(prop) {
                if (Object.getOwnPropertyDescriptor(Module, prop)) {
                    abort(`\`Module.${prop}\` was supplied but \`${prop}\` not included in INCOMING_MODULE_JS_API`);
                }
            }
            function isExportedByForceFilesystem(name) {
                return (name === 'FS_createPath' ||
                    name === 'FS_createDataFile' ||
                    name === 'FS_createPreloadedFile' ||
                    name === 'FS_unlink' ||
                    name === 'addRunDependency' ||
                    name === 'FS_createLazyFile' ||
                    name === 'FS_createDevice' ||
                    name === 'removeRunDependency');
            }
            function missingGlobal(sym, msg) {
                if (typeof globalThis !== 'undefined') {
                    Object.defineProperty(globalThis, sym, {
                        configurable: true,
                        get() {
                            warnOnce('`' + sym + '` is not longer defined by emscripten. ' + msg);
                            return undefined;
                        },
                    });
                }
            }
            missingGlobal('buffer', 'Please use HEAP8.buffer or wasmMemory.buffer');
            function missingLibrarySymbol(sym) {
                if (typeof globalThis !== 'undefined' && !Object.getOwnPropertyDescriptor(globalThis, sym)) {
                    Object.defineProperty(globalThis, sym, {
                        configurable: true,
                        get() {
                            let msg = '`' +
                                sym +
                                '` is a library symbol and not included by default; add it to your library.js __deps or to DEFAULT_LIBRARY_FUNCS_TO_INCLUDE on the command line';
                            let librarySymbol = sym;
                            if (!librarySymbol.startsWith('_')) {
                                librarySymbol = '$' + sym;
                            }
                            msg += " (e.g. -sDEFAULT_LIBRARY_FUNCS_TO_INCLUDE='" + librarySymbol + "')";
                            if (isExportedByForceFilesystem(sym)) {
                                msg +=
                                    '. Alternatively, forcing filesystem support (-sFORCE_FILESYSTEM) can export this for you';
                            }
                            warnOnce(msg);
                            return undefined;
                        },
                    });
                }
                unexportedRuntimeSymbol(sym);
            }
            function unexportedRuntimeSymbol(sym) {
                if (!Object.getOwnPropertyDescriptor(Module, sym)) {
                    Object.defineProperty(Module, sym, {
                        configurable: true,
                        get() {
                            let msg = "'" +
                                sym +
                                "' was not exported. add it to EXPORTED_RUNTIME_METHODS (see the Emscripten FAQ)";
                            if (isExportedByForceFilesystem(sym)) {
                                msg +=
                                    '. Alternatively, forcing filesystem support (-sFORCE_FILESYSTEM) can export this for you';
                            }
                            abort(msg);
                        },
                    });
                }
            }
            function ExitStatus(status) {
                this.name = 'ExitStatus';
                this.message = `Program terminated with exit(${status})`;
                this.status = status;
            }
            var callRuntimeCallbacks = callbacks => {
                while (callbacks.length > 0) {
                    callbacks.shift()(Module);
                }
            };
            var ptrToString = ptr => {
                assert(typeof ptr === 'number');
                ptr >>>= 0;
                return '0x' + ptr.toString(16).padStart(8, '0');
            };
            var warnOnce = text => {
                if (!warnOnce.shown)
                    warnOnce.shown = {};
                if (!warnOnce.shown[text]) {
                    warnOnce.shown[text] = 1;
                    if (ENVIRONMENT_IS_NODE)
                        text = 'warning: ' + text;
                    err(text);
                }
            };
            const UTF8Decoder = typeof TextDecoder !== 'undefined' ? new TextDecoder('utf8') : undefined;
            const UTF8ArrayToString = (heapOrArray, idx, maxBytesToRead) => {
                const endIdx = idx + maxBytesToRead;
                let endPtr = idx;
                while (heapOrArray[endPtr] && !(endPtr >= endIdx))
                    ++endPtr;
                if (endPtr - idx > 16 && heapOrArray.buffer && UTF8Decoder) {
                    return UTF8Decoder.decode(heapOrArray.subarray(idx, endPtr));
                }
                let str = '';
                while (idx < endPtr) {
                    let u0 = heapOrArray[idx++];
                    if (!(u0 & 128)) {
                        str += String.fromCharCode(u0);
                        continue;
                    }
                    const u1 = heapOrArray[idx++] & 63;
                    if ((u0 & 224) == 192) {
                        str += String.fromCharCode(((u0 & 31) << 6) | u1);
                        continue;
                    }
                    const u2 = heapOrArray[idx++] & 63;
                    if ((u0 & 240) == 224) {
                        u0 = ((u0 & 15) << 12) | (u1 << 6) | u2;
                    }
                    else {
                        if ((u0 & 248) != 240)
                            warnOnce('Invalid UTF-8 leading byte ' +
                                ptrToString(u0) +
                                ' encountered when deserializing a UTF-8 string in wasm memory to a JS string!');
                        u0 = ((u0 & 7) << 18) | (u1 << 12) | (u2 << 6) | (heapOrArray[idx++] & 63);
                    }
                    if (u0 < 65536) {
                        str += String.fromCharCode(u0);
                    }
                    else {
                        const ch = u0 - 65536;
                        str += String.fromCharCode(55296 | (ch >> 10), 56320 | (ch & 1023));
                    }
                }
                return str;
            };
            const UTF8ToString = (ptr, maxBytesToRead) => {
                assert(typeof ptr === 'number');
                return ptr ? UTF8ArrayToString(HEAPU8, ptr, maxBytesToRead) : '';
            };
            const ___assert_fail = (condition, filename, line, func) => {
                abort(`Assertion failed: ${UTF8ToString(condition)}, at: ` +
                    [
                        filename ? UTF8ToString(filename) : 'unknown filename',
                        line,
                        func ? UTF8ToString(func) : 'unknown function',
                    ]);
            };
            function ExceptionInfo(excPtr) {
                this.excPtr = excPtr;
                this.ptr = excPtr - 24;
                this.set_type = function (type) {
                    HEAPU32[(this.ptr + 4) >> 2] = type;
                };
                this.get_type = function () {
                    return HEAPU32[(this.ptr + 4) >> 2];
                };
                this.set_destructor = function (destructor) {
                    HEAPU32[(this.ptr + 8) >> 2] = destructor;
                };
                this.get_destructor = function () {
                    return HEAPU32[(this.ptr + 8) >> 2];
                };
                this.set_caught = function (caught) {
                    caught = caught ? 1 : 0;
                    HEAP8[(this.ptr + 12) >> 0] = caught;
                };
                this.get_caught = function () {
                    return HEAP8[(this.ptr + 12) >> 0] != 0;
                };
                this.set_rethrown = function (rethrown) {
                    rethrown = rethrown ? 1 : 0;
                    HEAP8[(this.ptr + 13) >> 0] = rethrown;
                };
                this.get_rethrown = function () {
                    return HEAP8[(this.ptr + 13) >> 0] != 0;
                };
                this.init = function (type, destructor) {
                    this.set_adjusted_ptr(0);
                    this.set_type(type);
                    this.set_destructor(destructor);
                };
                this.set_adjusted_ptr = function (adjustedPtr) {
                    HEAPU32[(this.ptr + 16) >> 2] = adjustedPtr;
                };
                this.get_adjusted_ptr = function () {
                    return HEAPU32[(this.ptr + 16) >> 2];
                };
                this.get_exception_ptr = function () {
                    const isPointer = ___cxa_is_pointer_type(this.get_type());
                    if (isPointer) {
                        return HEAPU32[this.excPtr >> 2];
                    }
                    const adjusted = this.get_adjusted_ptr();
                    if (adjusted !== 0)
                        return adjusted;
                    return this.excPtr;
                };
            }
            let exceptionLast = 0;
            let uncaughtExceptionCount = 0;
            function ___cxa_throw(ptr, type, destructor) {
                const info = new ExceptionInfo(ptr);
                info.init(type, destructor);
                exceptionLast = ptr;
                uncaughtExceptionCount++;
                assert(false, 'Exception thrown, but exception catching is not enabled. Compile with -sNO_DISABLE_EXCEPTION_CATCHING or -sEXCEPTION_CATCHING_ALLOWED=[..] to catch.');
            }
            const setErrNo = value => {
                HEAP32[___errno_location() >> 2] = value;
                return value;
            };
            var PATH = {
                isAbs: path => path.charAt(0) === '/',
                splitPath: filename => {
                    const splitPathRe = /^(\/?|)([\s\S]*?)((?:\.{1,2}|[^\/]+?|)(\.[^.\/]*|))(?:[\/]*)$/;
                    return splitPathRe.exec(filename).slice(1);
                },
                normalizeArray: (parts, allowAboveRoot) => {
                    let up = 0;
                    for (let i = parts.length - 1; i >= 0; i--) {
                        const last = parts[i];
                        if (last === '.') {
                            parts.splice(i, 1);
                        }
                        else if (last === '..') {
                            parts.splice(i, 1);
                            up++;
                        }
                        else if (up) {
                            parts.splice(i, 1);
                            up--;
                        }
                    }
                    if (allowAboveRoot) {
                        for (; up; up--) {
                            parts.unshift('..');
                        }
                    }
                    return parts;
                },
                normalize: path => {
                    const isAbsolute = PATH.isAbs(path);
                    const trailingSlash = path.substr(-1) === '/';
                    path = PATH.normalizeArray(path.split('/').filter(p => !!p), !isAbsolute).join('/');
                    if (!path && !isAbsolute) {
                        path = '.';
                    }
                    if (path && trailingSlash) {
                        path += '/';
                    }
                    return (isAbsolute ? '/' : '') + path;
                },
                dirname: path => {
                    const result = PATH.splitPath(path);
                    const root = result[0];
                    let dir = result[1];
                    if (!root && !dir) {
                        return '.';
                    }
                    if (dir) {
                        dir = dir.substr(0, dir.length - 1);
                    }
                    return root + dir;
                },
                basename: path => {
                    if (path === '/')
                        return '/';
                    path = PATH.normalize(path);
                    path = path.replace(/\/$/, '');
                    const lastSlash = path.lastIndexOf('/');
                    if (lastSlash === -1)
                        return path;
                    return path.substr(lastSlash + 1);
                },
                join: function () {
                    const paths = Array.prototype.slice.call(arguments);
                    return PATH.normalize(paths.join('/'));
                },
                join2: (l, r) => PATH.normalize(l + '/' + r),
            };
            const initRandomFill = () => {
                if (typeof crypto === 'object' && typeof crypto.getRandomValues === 'function') {
                    return view => crypto.getRandomValues(view);
                }
                if (ENVIRONMENT_IS_NODE) {
                    try {
                        const crypto_module = require('crypto');
                        const { randomFillSync } = crypto_module;
                        if (randomFillSync) {
                            return view => crypto_module.randomFillSync(view);
                        }
                        const { randomBytes } = crypto_module;
                        return view => (view.set(randomBytes(view.byteLength)), view);
                    }
                    catch (e) { }
                }
                abort('no cryptographic support found for randomDevice. consider polyfilling it if you want to use something insecure like Math.random(), e.g. put this in a --pre-js: var crypto = { getRandomValues: (array) => { for (var i = 0; i < array.length; i++) array[i] = (Math.random()*256)|0 } };');
            };
            var randomFill = view => (randomFill = initRandomFill())(view);
            var PATH_FS = {
                resolve: function () {
                    let resolvedPath = '';
                    let resolvedAbsolute = false;
                    for (let i = arguments.length - 1; i >= -1 && !resolvedAbsolute; i--) {
                        const path = i >= 0 ? arguments[i] : FS.cwd();
                        if (typeof path !== 'string') {
                            throw new TypeError('Arguments to path.resolve must be strings');
                        }
                        else if (!path) {
                            return '';
                        }
                        resolvedPath = path + '/' + resolvedPath;
                        resolvedAbsolute = PATH.isAbs(path);
                    }
                    resolvedPath = PATH.normalizeArray(resolvedPath.split('/').filter(p => !!p), !resolvedAbsolute).join('/');
                    return (resolvedAbsolute ? '/' : '') + resolvedPath || '.';
                },
                relative: (from, to) => {
                    from = PATH_FS.resolve(from).substr(1);
                    to = PATH_FS.resolve(to).substr(1);
                    function trim(arr) {
                        let start = 0;
                        for (; start < arr.length; start++) {
                            if (arr[start] !== '')
                                break;
                        }
                        let end = arr.length - 1;
                        for (; end >= 0; end--) {
                            if (arr[end] !== '')
                                break;
                        }
                        if (start > end)
                            return [];
                        return arr.slice(start, end - start + 1);
                    }
                    const fromParts = trim(from.split('/'));
                    const toParts = trim(to.split('/'));
                    const length = Math.min(fromParts.length, toParts.length);
                    let samePartsLength = length;
                    for (var i = 0; i < length; i++) {
                        if (fromParts[i] !== toParts[i]) {
                            samePartsLength = i;
                            break;
                        }
                    }
                    let outputParts = [];
                    for (var i = samePartsLength; i < fromParts.length; i++) {
                        outputParts.push('..');
                    }
                    outputParts = outputParts.concat(toParts.slice(samePartsLength));
                    return outputParts.join('/');
                },
            };
            let FS_stdin_getChar_buffer = [];
            const lengthBytesUTF8 = str => {
                let len = 0;
                for (let i = 0; i < str.length; ++i) {
                    const c = str.charCodeAt(i);
                    if (c <= 127) {
                        len++;
                    }
                    else if (c <= 2047) {
                        len += 2;
                    }
                    else if (c >= 55296 && c <= 57343) {
                        len += 4;
                        ++i;
                    }
                    else {
                        len += 3;
                    }
                }
                return len;
            };
            const stringToUTF8Array = (str, heap, outIdx, maxBytesToWrite) => {
                assert(typeof str === 'string');
                if (!(maxBytesToWrite > 0))
                    return 0;
                const startIdx = outIdx;
                const endIdx = outIdx + maxBytesToWrite - 1;
                for (let i = 0; i < str.length; ++i) {
                    let u = str.charCodeAt(i);
                    if (u >= 55296 && u <= 57343) {
                        const u1 = str.charCodeAt(++i);
                        u = (65536 + ((u & 1023) << 10)) | (u1 & 1023);
                    }
                    if (u <= 127) {
                        if (outIdx >= endIdx)
                            break;
                        heap[outIdx++] = u;
                    }
                    else if (u <= 2047) {
                        if (outIdx + 1 >= endIdx)
                            break;
                        heap[outIdx++] = 192 | (u >> 6);
                        heap[outIdx++] = 128 | (u & 63);
                    }
                    else if (u <= 65535) {
                        if (outIdx + 2 >= endIdx)
                            break;
                        heap[outIdx++] = 224 | (u >> 12);
                        heap[outIdx++] = 128 | ((u >> 6) & 63);
                        heap[outIdx++] = 128 | (u & 63);
                    }
                    else {
                        if (outIdx + 3 >= endIdx)
                            break;
                        if (u > 1114111)
                            warnOnce('Invalid Unicode code point ' +
                                ptrToString(u) +
                                ' encountered when serializing a JS string to a UTF-8 string in wasm memory! (Valid unicode code points should be in range 0-0x10FFFF).');
                        heap[outIdx++] = 240 | (u >> 18);
                        heap[outIdx++] = 128 | ((u >> 12) & 63);
                        heap[outIdx++] = 128 | ((u >> 6) & 63);
                        heap[outIdx++] = 128 | (u & 63);
                    }
                }
                heap[outIdx] = 0;
                return outIdx - startIdx;
            };
            function intArrayFromString(stringy, dontAddNull, length) {
                const len = length > 0 ? length : lengthBytesUTF8(stringy) + 1;
                const u8array = new Array(len);
                const numBytesWritten = stringToUTF8Array(stringy, u8array, 0, u8array.length);
                if (dontAddNull)
                    u8array.length = numBytesWritten;
                return u8array;
            }
            const FS_stdin_getChar = () => {
                if (!FS_stdin_getChar_buffer.length) {
                    let result = null;
                    if (ENVIRONMENT_IS_NODE) {
                        const BUFSIZE = 256;
                        const buf = Buffer.alloc(BUFSIZE);
                        let bytesRead = 0;
                        const { fd } = process.stdin;
                        try {
                            bytesRead = fs.readSync(fd, buf, 0, BUFSIZE, -1);
                        }
                        catch (e) {
                            if (e.toString().includes('EOF'))
                                bytesRead = 0;
                            else
                                throw e;
                        }
                        if (bytesRead > 0) {
                            result = buf.slice(0, bytesRead).toString('utf-8');
                        }
                        else {
                            result = null;
                        }
                    }
                    else if (typeof window !== 'undefined' && typeof window.prompt === 'function') {
                        result = window.prompt('Input: ');
                        if (result !== null) {
                            result += '\n';
                        }
                    }
                    else if (typeof readline === 'function') {
                        result = readline();
                        if (result !== null) {
                            result += '\n';
                        }
                    }
                    if (!result) {
                        return null;
                    }
                    FS_stdin_getChar_buffer = intArrayFromString(result, true);
                }
                return FS_stdin_getChar_buffer.shift();
            };
            var TTY = {
                ttys: [],
                init: function () { },
                shutdown: function () { },
                register: function (dev, ops) {
                    TTY.ttys[dev] = { input: [], output: [], ops: ops };
                    FS.registerDevice(dev, TTY.stream_ops);
                },
                stream_ops: {
                    open: function (stream) {
                        const tty = TTY.ttys[stream.node.rdev];
                        if (!tty) {
                            throw new FS.ErrnoError(43);
                        }
                        stream.tty = tty;
                        stream.seekable = false;
                    },
                    close: function (stream) {
                        stream.tty.ops.fsync(stream.tty);
                    },
                    fsync: function (stream) {
                        stream.tty.ops.fsync(stream.tty);
                    },
                    read: function (stream, buffer, offset, length, pos) {
                        if (!stream.tty || !stream.tty.ops.get_char) {
                            throw new FS.ErrnoError(60);
                        }
                        let bytesRead = 0;
                        for (let i = 0; i < length; i++) {
                            var result;
                            try {
                                result = stream.tty.ops.get_char(stream.tty);
                            }
                            catch (e) {
                                throw new FS.ErrnoError(29);
                            }
                            if (result === undefined && bytesRead === 0) {
                                throw new FS.ErrnoError(6);
                            }
                            if (result === null || result === undefined)
                                break;
                            bytesRead++;
                            buffer[offset + i] = result;
                        }
                        if (bytesRead) {
                            stream.node.timestamp = Date.now();
                        }
                        return bytesRead;
                    },
                    write: function (stream, buffer, offset, length, pos) {
                        if (!stream.tty || !stream.tty.ops.put_char) {
                            throw new FS.ErrnoError(60);
                        }
                        try {
                            for (var i = 0; i < length; i++) {
                                stream.tty.ops.put_char(stream.tty, buffer[offset + i]);
                            }
                        }
                        catch (e) {
                            throw new FS.ErrnoError(29);
                        }
                        if (length) {
                            stream.node.timestamp = Date.now();
                        }
                        return i;
                    },
                },
                default_tty_ops: {
                    get_char: function (tty) {
                        return FS_stdin_getChar();
                    },
                    put_char: function (tty, val) {
                        if (val === null || val === 10) {
                            out(UTF8ArrayToString(tty.output, 0));
                            tty.output = [];
                        }
                        else if (val != 0)
                            tty.output.push(val);
                    },
                    fsync: function (tty) {
                        if (tty.output && tty.output.length > 0) {
                            out(UTF8ArrayToString(tty.output, 0));
                            tty.output = [];
                        }
                    },
                    ioctl_tcgets: function (tty) {
                        return {
                            c_iflag: 25856,
                            c_oflag: 5,
                            c_cflag: 191,
                            c_lflag: 35387,
                            c_cc: [
                                3, 28, 127, 21, 4, 0, 1, 0, 17, 19, 26, 0, 18, 15, 23, 22, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                0, 0, 0, 0, 0, 0, 0,
                            ],
                        };
                    },
                    ioctl_tcsets: function (tty, optional_actions, data) {
                        return 0;
                    },
                    ioctl_tiocgwinsz: function (tty) {
                        return [24, 80];
                    },
                },
                default_tty1_ops: {
                    put_char: function (tty, val) {
                        if (val === null || val === 10) {
                            err(UTF8ArrayToString(tty.output, 0));
                            tty.output = [];
                        }
                        else if (val != 0)
                            tty.output.push(val);
                    },
                    fsync: function (tty) {
                        if (tty.output && tty.output.length > 0) {
                            err(UTF8ArrayToString(tty.output, 0));
                            tty.output = [];
                        }
                    },
                },
            };
            const mmapAlloc = size => {
                abort('internal error: mmapAlloc called but `emscripten_builtin_memalign` native symbol not exported');
            };
            var MEMFS = {
                ops_table: null,
                mount(mount) {
                    return MEMFS.createNode(null, '/', 16384 | 511, 0);
                },
                createNode(parent, name, mode, dev) {
                    if (FS.isBlkdev(mode) || FS.isFIFO(mode)) {
                        throw new FS.ErrnoError(63);
                    }
                    if (!MEMFS.ops_table) {
                        MEMFS.ops_table = {
                            dir: {
                                node: {
                                    getattr: MEMFS.node_ops.getattr,
                                    setattr: MEMFS.node_ops.setattr,
                                    lookup: MEMFS.node_ops.lookup,
                                    mknod: MEMFS.node_ops.mknod,
                                    rename: MEMFS.node_ops.rename,
                                    unlink: MEMFS.node_ops.unlink,
                                    rmdir: MEMFS.node_ops.rmdir,
                                    readdir: MEMFS.node_ops.readdir,
                                    symlink: MEMFS.node_ops.symlink,
                                },
                                stream: { llseek: MEMFS.stream_ops.llseek },
                            },
                            file: {
                                node: {
                                    getattr: MEMFS.node_ops.getattr,
                                    setattr: MEMFS.node_ops.setattr,
                                },
                                stream: {
                                    llseek: MEMFS.stream_ops.llseek,
                                    read: MEMFS.stream_ops.read,
                                    write: MEMFS.stream_ops.write,
                                    allocate: MEMFS.stream_ops.allocate,
                                    mmap: MEMFS.stream_ops.mmap,
                                    msync: MEMFS.stream_ops.msync,
                                },
                            },
                            link: {
                                node: {
                                    getattr: MEMFS.node_ops.getattr,
                                    setattr: MEMFS.node_ops.setattr,
                                    readlink: MEMFS.node_ops.readlink,
                                },
                                stream: {},
                            },
                            chrdev: {
                                node: {
                                    getattr: MEMFS.node_ops.getattr,
                                    setattr: MEMFS.node_ops.setattr,
                                },
                                stream: FS.chrdev_stream_ops,
                            },
                        };
                    }
                    const node = FS.createNode(parent, name, mode, dev);
                    if (FS.isDir(node.mode)) {
                        node.node_ops = MEMFS.ops_table.dir.node;
                        node.stream_ops = MEMFS.ops_table.dir.stream;
                        node.contents = {};
                    }
                    else if (FS.isFile(node.mode)) {
                        node.node_ops = MEMFS.ops_table.file.node;
                        node.stream_ops = MEMFS.ops_table.file.stream;
                        node.usedBytes = 0;
                        node.contents = null;
                    }
                    else if (FS.isLink(node.mode)) {
                        node.node_ops = MEMFS.ops_table.link.node;
                        node.stream_ops = MEMFS.ops_table.link.stream;
                    }
                    else if (FS.isChrdev(node.mode)) {
                        node.node_ops = MEMFS.ops_table.chrdev.node;
                        node.stream_ops = MEMFS.ops_table.chrdev.stream;
                    }
                    node.timestamp = Date.now();
                    if (parent) {
                        parent.contents[name] = node;
                        parent.timestamp = node.timestamp;
                    }
                    return node;
                },
                getFileDataAsTypedArray(node) {
                    if (!node.contents)
                        return new Uint8Array(0);
                    if (node.contents.subarray)
                        return node.contents.subarray(0, node.usedBytes);
                    return new Uint8Array(node.contents);
                },
                expandFileStorage(node, newCapacity) {
                    const prevCapacity = node.contents ? node.contents.length : 0;
                    if (prevCapacity >= newCapacity)
                        return;
                    const CAPACITY_DOUBLING_MAX = 1024 * 1024;
                    newCapacity = Math.max(newCapacity, (prevCapacity * (prevCapacity < CAPACITY_DOUBLING_MAX ? 2 : 1.125)) >>> 0);
                    if (prevCapacity != 0)
                        newCapacity = Math.max(newCapacity, 256);
                    const oldContents = node.contents;
                    node.contents = new Uint8Array(newCapacity);
                    if (node.usedBytes > 0)
                        node.contents.set(oldContents.subarray(0, node.usedBytes), 0);
                },
                resizeFileStorage(node, newSize) {
                    if (node.usedBytes == newSize)
                        return;
                    if (newSize == 0) {
                        node.contents = null;
                        node.usedBytes = 0;
                    }
                    else {
                        const oldContents = node.contents;
                        node.contents = new Uint8Array(newSize);
                        if (oldContents) {
                            node.contents.set(oldContents.subarray(0, Math.min(newSize, node.usedBytes)));
                        }
                        node.usedBytes = newSize;
                    }
                },
                node_ops: {
                    getattr(node) {
                        const attr = {};
                        attr.dev = FS.isChrdev(node.mode) ? node.id : 1;
                        attr.ino = node.id;
                        attr.mode = node.mode;
                        attr.nlink = 1;
                        attr.uid = 0;
                        attr.gid = 0;
                        attr.rdev = node.rdev;
                        if (FS.isDir(node.mode)) {
                            attr.size = 4096;
                        }
                        else if (FS.isFile(node.mode)) {
                            attr.size = node.usedBytes;
                        }
                        else if (FS.isLink(node.mode)) {
                            attr.size = node.link.length;
                        }
                        else {
                            attr.size = 0;
                        }
                        attr.atime = new Date(node.timestamp);
                        attr.mtime = new Date(node.timestamp);
                        attr.ctime = new Date(node.timestamp);
                        attr.blksize = 4096;
                        attr.blocks = Math.ceil(attr.size / attr.blksize);
                        return attr;
                    },
                    setattr(node, attr) {
                        if (attr.mode !== undefined) {
                            node.mode = attr.mode;
                        }
                        if (attr.timestamp !== undefined) {
                            node.timestamp = attr.timestamp;
                        }
                        if (attr.size !== undefined) {
                            MEMFS.resizeFileStorage(node, attr.size);
                        }
                    },
                    lookup(parent, name) {
                        throw FS.genericErrors[44];
                    },
                    mknod(parent, name, mode, dev) {
                        return MEMFS.createNode(parent, name, mode, dev);
                    },
                    rename(old_node, new_dir, new_name) {
                        if (FS.isDir(old_node.mode)) {
                            let new_node;
                            try {
                                new_node = FS.lookupNode(new_dir, new_name);
                            }
                            catch (e) { }
                            if (new_node) {
                                for (const i in new_node.contents) {
                                    throw new FS.ErrnoError(55);
                                }
                            }
                        }
                        delete old_node.parent.contents[old_node.name];
                        old_node.parent.timestamp = Date.now();
                        old_node.name = new_name;
                        new_dir.contents[new_name] = old_node;
                        new_dir.timestamp = old_node.parent.timestamp;
                        old_node.parent = new_dir;
                    },
                    unlink(parent, name) {
                        delete parent.contents[name];
                        parent.timestamp = Date.now();
                    },
                    rmdir(parent, name) {
                        const node = FS.lookupNode(parent, name);
                        for (const i in node.contents) {
                            throw new FS.ErrnoError(55);
                        }
                        delete parent.contents[name];
                        parent.timestamp = Date.now();
                    },
                    readdir(node) {
                        const entries = ['.', '..'];
                        for (const key in node.contents) {
                            if (!node.contents.hasOwnProperty(key)) {
                                continue;
                            }
                            entries.push(key);
                        }
                        return entries;
                    },
                    symlink(parent, newname, oldpath) {
                        const node = MEMFS.createNode(parent, newname, 511 | 40960, 0);
                        node.link = oldpath;
                        return node;
                    },
                    readlink(node) {
                        if (!FS.isLink(node.mode)) {
                            throw new FS.ErrnoError(28);
                        }
                        return node.link;
                    },
                },
                stream_ops: {
                    read(stream, buffer, offset, length, position) {
                        const { contents } = stream.node;
                        if (position >= stream.node.usedBytes)
                            return 0;
                        const size = Math.min(stream.node.usedBytes - position, length);
                        assert(size >= 0);
                        if (size > 8 && contents.subarray) {
                            buffer.set(contents.subarray(position, position + size), offset);
                        }
                        else {
                            for (let i = 0; i < size; i++)
                                buffer[offset + i] = contents[position + i];
                        }
                        return size;
                    },
                    write(stream, buffer, offset, length, position, canOwn) {
                        assert(!(buffer instanceof ArrayBuffer));
                        if (buffer.buffer === HEAP8.buffer) {
                            canOwn = false;
                        }
                        if (!length)
                            return 0;
                        const { node } = stream;
                        node.timestamp = Date.now();
                        if (buffer.subarray && (!node.contents || node.contents.subarray)) {
                            if (canOwn) {
                                assert(position === 0, 'canOwn must imply no weird position inside the file');
                                node.contents = buffer.subarray(offset, offset + length);
                                node.usedBytes = length;
                                return length;
                            }
                            if (node.usedBytes === 0 && position === 0) {
                                node.contents = buffer.slice(offset, offset + length);
                                node.usedBytes = length;
                                return length;
                            }
                            if (position + length <= node.usedBytes) {
                                node.contents.set(buffer.subarray(offset, offset + length), position);
                                return length;
                            }
                        }
                        MEMFS.expandFileStorage(node, position + length);
                        if (node.contents.subarray && buffer.subarray) {
                            node.contents.set(buffer.subarray(offset, offset + length), position);
                        }
                        else {
                            for (let i = 0; i < length; i++) {
                                node.contents[position + i] = buffer[offset + i];
                            }
                        }
                        node.usedBytes = Math.max(node.usedBytes, position + length);
                        return length;
                    },
                    llseek(stream, offset, whence) {
                        let position = offset;
                        if (whence === 1) {
                            position += stream.position;
                        }
                        else if (whence === 2) {
                            if (FS.isFile(stream.node.mode)) {
                                position += stream.node.usedBytes;
                            }
                        }
                        if (position < 0) {
                            throw new FS.ErrnoError(28);
                        }
                        return position;
                    },
                    allocate(stream, offset, length) {
                        MEMFS.expandFileStorage(stream.node, offset + length);
                        stream.node.usedBytes = Math.max(stream.node.usedBytes, offset + length);
                    },
                    mmap(stream, length, position, prot, flags) {
                        if (!FS.isFile(stream.node.mode)) {
                            throw new FS.ErrnoError(43);
                        }
                        let ptr;
                        let allocated;
                        let { contents } = stream.node;
                        if (!(flags & 2) && contents.buffer === HEAP8.buffer) {
                            allocated = false;
                            ptr = contents.byteOffset;
                        }
                        else {
                            if (position > 0 || position + length < contents.length) {
                                if (contents.subarray) {
                                    contents = contents.subarray(position, position + length);
                                }
                                else {
                                    contents = Array.prototype.slice.call(contents, position, position + length);
                                }
                            }
                            allocated = true;
                            ptr = mmapAlloc(length);
                            if (!ptr) {
                                throw new FS.ErrnoError(48);
                            }
                            HEAP8.set(contents, ptr);
                        }
                        return { ptr: ptr, allocated: allocated };
                    },
                    msync(stream, buffer, offset, length, mmapFlags) {
                        MEMFS.stream_ops.write(stream, buffer, 0, length, offset, false);
                        return 0;
                    },
                },
            };
            const asyncLoad = (url, onload, onerror, noRunDep) => {
                const dep = !noRunDep ? getUniqueRunDependency(`al ${url}`) : '';
                readAsync(url, arrayBuffer => {
                    assert(arrayBuffer, `Loading data file "${url}" failed (no arrayBuffer).`);
                    onload(new Uint8Array(arrayBuffer));
                    if (dep)
                        removeRunDependency(dep);
                }, event => {
                    if (onerror) {
                        onerror();
                    }
                    else {
                        throw `Loading data file "${url}" failed.`;
                    }
                });
                if (dep)
                    addRunDependency(dep);
            };
            const preloadPlugins = Module.preloadPlugins || [];
            function FS_handledByPreloadPlugin(byteArray, fullname, finish, onerror) {
                if (typeof Browser !== 'undefined')
                    Browser.init();
                let handled = false;
                preloadPlugins.forEach(function (plugin) {
                    if (handled)
                        return;
                    if (plugin.canHandle(fullname)) {
                        plugin.handle(byteArray, fullname, finish, onerror);
                        handled = true;
                    }
                });
                return handled;
            }
            function FS_createPreloadedFile(parent, name, url, canRead, canWrite, onload, onerror, dontCreateFile, canOwn, preFinish) {
                const fullname = name ? PATH_FS.resolve(PATH.join2(parent, name)) : parent;
                const dep = getUniqueRunDependency(`cp ${fullname}`);
                function processData(byteArray) {
                    function finish(byteArray) {
                        if (preFinish)
                            preFinish();
                        if (!dontCreateFile) {
                            FS.createDataFile(parent, name, byteArray, canRead, canWrite, canOwn);
                        }
                        if (onload)
                            onload();
                        removeRunDependency(dep);
                    }
                    if (FS_handledByPreloadPlugin(byteArray, fullname, finish, () => {
                        if (onerror)
                            onerror();
                        removeRunDependency(dep);
                    })) {
                        return;
                    }
                    finish(byteArray);
                }
                addRunDependency(dep);
                if (typeof url === 'string') {
                    asyncLoad(url, byteArray => processData(byteArray), onerror);
                }
                else {
                    processData(url);
                }
            }
            function FS_modeStringToFlags(str) {
                const flagModes = {
                    r: 0,
                    'r+': 2,
                    w: 512 | 64 | 1,
                    'w+': 512 | 64 | 2,
                    a: 1024 | 64 | 1,
                    'a+': 1024 | 64 | 2,
                };
                const flags = flagModes[str];
                if (typeof flags === 'undefined') {
                    throw new Error(`Unknown file open mode: ${str}`);
                }
                return flags;
            }
            function FS_getMode(canRead, canWrite) {
                let mode = 0;
                if (canRead)
                    mode |= 292 | 73;
                if (canWrite)
                    mode |= 146;
                return mode;
            }
            const ERRNO_MESSAGES = {
                0: 'Success',
                1: 'Arg list too long',
                2: 'Permission denied',
                3: 'Address already in use',
                4: 'Address not available',
                5: 'Address family not supported by protocol family',
                6: 'No more processes',
                7: 'Socket already connected',
                8: 'Bad file number',
                9: 'Trying to read unreadable message',
                10: 'Mount device busy',
                11: 'Operation canceled',
                12: 'No children',
                13: 'Connection aborted',
                14: 'Connection refused',
                15: 'Connection reset by peer',
                16: 'File locking deadlock error',
                17: 'Destination address required',
                18: 'Math arg out of domain of func',
                19: 'Quota exceeded',
                20: 'File exists',
                21: 'Bad address',
                22: 'File too large',
                23: 'Host is unreachable',
                24: 'Identifier removed',
                25: 'Illegal byte sequence',
                26: 'Connection already in progress',
                27: 'Interrupted system call',
                28: 'Invalid argument',
                29: 'I/O error',
                30: 'Socket is already connected',
                31: 'Is a directory',
                32: 'Too many symbolic links',
                33: 'Too many open files',
                34: 'Too many links',
                35: 'Message too long',
                36: 'Multihop attempted',
                37: 'File or path name too long',
                38: 'Network interface is not configured',
                39: 'Connection reset by network',
                40: 'Network is unreachable',
                41: 'Too many open files in system',
                42: 'No buffer space available',
                43: 'No such device',
                44: 'No such file or directory',
                45: 'Exec format error',
                46: 'No record locks available',
                47: 'The link has been severed',
                48: 'Not enough core',
                49: 'No message of desired type',
                50: 'Protocol not available',
                51: 'No space left on device',
                52: 'Function not implemented',
                53: 'Socket is not connected',
                54: 'Not a directory',
                55: 'Directory not empty',
                56: 'State not recoverable',
                57: 'Socket operation on non-socket',
                59: 'Not a typewriter',
                60: 'No such device or address',
                61: 'Value too large for defined data type',
                62: 'Previous owner died',
                63: 'Not super-user',
                64: 'Broken pipe',
                65: 'Protocol error',
                66: 'Unknown protocol',
                67: 'Protocol wrong type for socket',
                68: 'Math result not representable',
                69: 'Read only file system',
                70: 'Illegal seek',
                71: 'No such process',
                72: 'Stale file handle',
                73: 'Connection timed out',
                74: 'Text file busy',
                75: 'Cross-device link',
                100: 'Device not a stream',
                101: 'Bad font file fmt',
                102: 'Invalid slot',
                103: 'Invalid request code',
                104: 'No anode',
                105: 'Block device required',
                106: 'Channel number out of range',
                107: 'Level 3 halted',
                108: 'Level 3 reset',
                109: 'Link number out of range',
                110: 'Protocol driver not attached',
                111: 'No CSI structure available',
                112: 'Level 2 halted',
                113: 'Invalid exchange',
                114: 'Invalid request descriptor',
                115: 'Exchange full',
                116: 'No data (for no delay io)',
                117: 'Timer expired',
                118: 'Out of streams resources',
                119: 'Machine is not on the network',
                120: 'Package not installed',
                121: 'The object is remote',
                122: 'Advertise error',
                123: 'Srmount error',
                124: 'Communication error on send',
                125: 'Cross mount point (not really error)',
                126: 'Given log. name not unique',
                127: 'f.d. invalid for this operation',
                128: 'Remote address changed',
                129: 'Can   access a needed shared lib',
                130: 'Accessing a corrupted shared lib',
                131: '.lib section in a.out corrupted',
                132: 'Attempting to link in too many libs',
                133: 'Attempting to exec a shared library',
                135: 'Streams pipe error',
                136: 'Too many users',
                137: 'Socket type not supported',
                138: 'Not supported',
                139: 'Protocol family not supported',
                140: "Can't send after socket shutdown",
                141: 'Too many references',
                142: 'Host is down',
                148: 'No medium (in tape drive)',
                156: 'Level 2 not synchronized',
            };
            let ERRNO_CODES = {};
            function demangle(func) {
                warnOnce('warning: build with -sDEMANGLE_SUPPORT to link in libcxxabi demangling');
                return func;
            }
            function demangleAll(text) {
                const regex = /\b_Z[\w\d_]+/g;
                return text.replace(regex, function (x) {
                    const y = demangle(x);
                    return x === y ? x : y + ' [' + x + ']';
                });
            }
            var FS = {
                root: null,
                mounts: [],
                devices: {},
                streams: [],
                nextInode: 1,
                nameTable: null,
                currentPath: '/',
                initialized: false,
                ignorePermissions: true,
                ErrnoError: null,
                genericErrors: {},
                filesystems: null,
                syncFSRequests: 0,
                lookupPath: (path, opts = {}) => {
                    path = PATH_FS.resolve(path);
                    if (!path)
                        return { path: '', node: null };
                    const defaults = { follow_mount: true, recurse_count: 0 };
                    opts = Object.assign(defaults, opts);
                    if (opts.recurse_count > 8) {
                        throw new FS.ErrnoError(32);
                    }
                    const parts = path.split('/').filter(p => !!p);
                    let current = FS.root;
                    let current_path = '/';
                    for (let i = 0; i < parts.length; i++) {
                        const islast = i === parts.length - 1;
                        if (islast && opts.parent) {
                            break;
                        }
                        current = FS.lookupNode(current, parts[i]);
                        current_path = PATH.join2(current_path, parts[i]);
                        if (FS.isMountpoint(current)) {
                            if (!islast || (islast && opts.follow_mount)) {
                                current = current.mounted.root;
                            }
                        }
                        if (!islast || opts.follow) {
                            let count = 0;
                            while (FS.isLink(current.mode)) {
                                const link = FS.readlink(current_path);
                                current_path = PATH_FS.resolve(PATH.dirname(current_path), link);
                                const lookup = FS.lookupPath(current_path, {
                                    recurse_count: opts.recurse_count + 1,
                                });
                                current = lookup.node;
                                if (count++ > 40) {
                                    throw new FS.ErrnoError(32);
                                }
                            }
                        }
                    }
                    return { path: current_path, node: current };
                },
                getPath: node => {
                    let path;
                    while (true) {
                        if (FS.isRoot(node)) {
                            const mount = node.mount.mountpoint;
                            if (!path)
                                return mount;
                            return mount[mount.length - 1] !== '/' ? `${mount}/${path}` : mount + path;
                        }
                        path = path ? `${node.name}/${path}` : node.name;
                        node = node.parent;
                    }
                },
                hashName: (parentid, name) => {
                    let hash = 0;
                    for (let i = 0; i < name.length; i++) {
                        hash = ((hash << 5) - hash + name.charCodeAt(i)) | 0;
                    }
                    return ((parentid + hash) >>> 0) % FS.nameTable.length;
                },
                hashAddNode: node => {
                    const hash = FS.hashName(node.parent.id, node.name);
                    node.name_next = FS.nameTable[hash];
                    FS.nameTable[hash] = node;
                },
                hashRemoveNode: node => {
                    const hash = FS.hashName(node.parent.id, node.name);
                    if (FS.nameTable[hash] === node) {
                        FS.nameTable[hash] = node.name_next;
                    }
                    else {
                        let current = FS.nameTable[hash];
                        while (current) {
                            if (current.name_next === node) {
                                current.name_next = node.name_next;
                                break;
                            }
                            current = current.name_next;
                        }
                    }
                },
                lookupNode: (parent, name) => {
                    const errCode = FS.mayLookup(parent);
                    if (errCode) {
                        throw new FS.ErrnoError(errCode, parent);
                    }
                    const hash = FS.hashName(parent.id, name);
                    for (let node = FS.nameTable[hash]; node; node = node.name_next) {
                        const nodeName = node.name;
                        if (node.parent.id === parent.id && nodeName === name) {
                            return node;
                        }
                    }
                    return FS.lookup(parent, name);
                },
                createNode: (parent, name, mode, rdev) => {
                    assert(typeof parent === 'object');
                    const node = new FS.FSNode(parent, name, mode, rdev);
                    FS.hashAddNode(node);
                    return node;
                },
                destroyNode: node => {
                    FS.hashRemoveNode(node);
                },
                isRoot: node => node === node.parent,
                isMountpoint: node => !!node.mounted,
                isFile: mode => (mode & 61440) === 32768,
                isDir: mode => (mode & 61440) === 16384,
                isLink: mode => (mode & 61440) === 40960,
                isChrdev: mode => (mode & 61440) === 8192,
                isBlkdev: mode => (mode & 61440) === 24576,
                isFIFO: mode => (mode & 61440) === 4096,
                isSocket: mode => (mode & 49152) === 49152,
                flagsToPermissionString: flag => {
                    let perms = ['r', 'w', 'rw'][flag & 3];
                    if (flag & 512) {
                        perms += 'w';
                    }
                    return perms;
                },
                nodePermissions: (node, perms) => {
                    if (FS.ignorePermissions) {
                        return 0;
                    }
                    if (perms.includes('r') && !(node.mode & 292)) {
                        return 2;
                    }
                    if (perms.includes('w') && !(node.mode & 146)) {
                        return 2;
                    }
                    if (perms.includes('x') && !(node.mode & 73)) {
                        return 2;
                    }
                    return 0;
                },
                mayLookup: dir => {
                    const errCode = FS.nodePermissions(dir, 'x');
                    if (errCode)
                        return errCode;
                    if (!dir.node_ops.lookup)
                        return 2;
                    return 0;
                },
                mayCreate: (dir, name) => {
                    try {
                        const node = FS.lookupNode(dir, name);
                        return 20;
                    }
                    catch (e) { }
                    return FS.nodePermissions(dir, 'wx');
                },
                mayDelete: (dir, name, isdir) => {
                    let node;
                    try {
                        node = FS.lookupNode(dir, name);
                    }
                    catch (e) {
                        return e.errno;
                    }
                    const errCode = FS.nodePermissions(dir, 'wx');
                    if (errCode) {
                        return errCode;
                    }
                    if (isdir) {
                        if (!FS.isDir(node.mode)) {
                            return 54;
                        }
                        if (FS.isRoot(node) || FS.getPath(node) === FS.cwd()) {
                            return 10;
                        }
                    }
                    else if (FS.isDir(node.mode)) {
                        return 31;
                    }
                    return 0;
                },
                mayOpen: (node, flags) => {
                    if (!node) {
                        return 44;
                    }
                    if (FS.isLink(node.mode)) {
                        return 32;
                    }
                    if (FS.isDir(node.mode)) {
                        if (FS.flagsToPermissionString(flags) !== 'r' || flags & 512) {
                            return 31;
                        }
                    }
                    return FS.nodePermissions(node, FS.flagsToPermissionString(flags));
                },
                MAX_OPEN_FDS: 4096,
                nextfd: () => {
                    for (let fd = 0; fd <= FS.MAX_OPEN_FDS; fd++) {
                        if (!FS.streams[fd]) {
                            return fd;
                        }
                    }
                    throw new FS.ErrnoError(33);
                },
                getStreamChecked: fd => {
                    const stream = FS.getStream(fd);
                    if (!stream) {
                        throw new FS.ErrnoError(8);
                    }
                    return stream;
                },
                getStream: fd => FS.streams[fd],
                createStream: (stream, fd = -1) => {
                    if (!FS.FSStream) {
                        FS.FSStream = function () {
                            this.shared = {};
                        };
                        FS.FSStream.prototype = {};
                        Object.defineProperties(FS.FSStream.prototype, {
                            object: {
                                get() {
                                    return this.node;
                                },
                                set(val) {
                                    this.node = val;
                                },
                            },
                            isRead: {
                                get() {
                                    return (this.flags & 2097155) !== 1;
                                },
                            },
                            isWrite: {
                                get() {
                                    return (this.flags & 2097155) !== 0;
                                },
                            },
                            isAppend: {
                                get() {
                                    return this.flags & 1024;
                                },
                            },
                            flags: {
                                get() {
                                    return this.shared.flags;
                                },
                                set(val) {
                                    this.shared.flags = val;
                                },
                            },
                            position: {
                                get() {
                                    return this.shared.position;
                                },
                                set(val) {
                                    this.shared.position = val;
                                },
                            },
                        });
                    }
                    stream = Object.assign(new FS.FSStream(), stream);
                    if (fd == -1) {
                        fd = FS.nextfd();
                    }
                    stream.fd = fd;
                    FS.streams[fd] = stream;
                    return stream;
                },
                closeStream: fd => {
                    FS.streams[fd] = null;
                },
                chrdev_stream_ops: {
                    open: stream => {
                        const device = FS.getDevice(stream.node.rdev);
                        stream.stream_ops = device.stream_ops;
                        if (stream.stream_ops.open) {
                            stream.stream_ops.open(stream);
                        }
                    },
                    llseek: () => {
                        throw new FS.ErrnoError(70);
                    },
                },
                major: dev => dev >> 8,
                minor: dev => dev & 255,
                makedev: (ma, mi) => (ma << 8) | mi,
                registerDevice: (dev, ops) => {
                    FS.devices[dev] = { stream_ops: ops };
                },
                getDevice: dev => FS.devices[dev],
                getMounts: mount => {
                    const mounts = [];
                    const check = [mount];
                    while (check.length) {
                        const m = check.pop();
                        mounts.push(m);
                        check.push.apply(check, m.mounts);
                    }
                    return mounts;
                },
                syncfs: (populate, callback) => {
                    if (typeof populate === 'function') {
                        callback = populate;
                        populate = false;
                    }
                    FS.syncFSRequests++;
                    if (FS.syncFSRequests > 1) {
                        err(`warning: ${FS.syncFSRequests} FS.syncfs operations in flight at once, probably just doing extra work`);
                    }
                    const mounts = FS.getMounts(FS.root.mount);
                    let completed = 0;
                    function doCallback(errCode) {
                        assert(FS.syncFSRequests > 0);
                        FS.syncFSRequests--;
                        return callback(errCode);
                    }
                    function done(errCode) {
                        if (errCode) {
                            if (!done.errored) {
                                done.errored = true;
                                return doCallback(errCode);
                            }
                            return;
                        }
                        if (++completed >= mounts.length) {
                            doCallback(null);
                        }
                    }
                    mounts.forEach(mount => {
                        if (!mount.type.syncfs) {
                            return done(null);
                        }
                        mount.type.syncfs(mount, populate, done);
                    });
                },
                mount: (type, opts, mountpoint) => {
                    if (typeof type === 'string') {
                        throw type;
                    }
                    const root = mountpoint === '/';
                    const pseudo = !mountpoint;
                    let node;
                    if (root && FS.root) {
                        throw new FS.ErrnoError(10);
                    }
                    else if (!root && !pseudo) {
                        const lookup = FS.lookupPath(mountpoint, { follow_mount: false });
                        mountpoint = lookup.path;
                        node = lookup.node;
                        if (FS.isMountpoint(node)) {
                            throw new FS.ErrnoError(10);
                        }
                        if (!FS.isDir(node.mode)) {
                            throw new FS.ErrnoError(54);
                        }
                    }
                    const mount = {
                        type: type,
                        opts: opts,
                        mountpoint: mountpoint,
                        mounts: [],
                    };
                    const mountRoot = type.mount(mount);
                    mountRoot.mount = mount;
                    mount.root = mountRoot;
                    if (root) {
                        FS.root = mountRoot;
                    }
                    else if (node) {
                        node.mounted = mount;
                        if (node.mount) {
                            node.mount.mounts.push(mount);
                        }
                    }
                    return mountRoot;
                },
                unmount: mountpoint => {
                    const lookup = FS.lookupPath(mountpoint, { follow_mount: false });
                    if (!FS.isMountpoint(lookup.node)) {
                        throw new FS.ErrnoError(28);
                    }
                    const { node } = lookup;
                    const mount = node.mounted;
                    const mounts = FS.getMounts(mount);
                    Object.keys(FS.nameTable).forEach(hash => {
                        let current = FS.nameTable[hash];
                        while (current) {
                            const next = current.name_next;
                            if (mounts.includes(current.mount)) {
                                FS.destroyNode(current);
                            }
                            current = next;
                        }
                    });
                    node.mounted = null;
                    const idx = node.mount.mounts.indexOf(mount);
                    assert(idx !== -1);
                    node.mount.mounts.splice(idx, 1);
                },
                lookup: (parent, name) => parent.node_ops.lookup(parent, name),
                mknod: (path, mode, dev) => {
                    const lookup = FS.lookupPath(path, { parent: true });
                    const parent = lookup.node;
                    const name = PATH.basename(path);
                    if (!name || name === '.' || name === '..') {
                        throw new FS.ErrnoError(28);
                    }
                    const errCode = FS.mayCreate(parent, name);
                    if (errCode) {
                        throw new FS.ErrnoError(errCode);
                    }
                    if (!parent.node_ops.mknod) {
                        throw new FS.ErrnoError(63);
                    }
                    return parent.node_ops.mknod(parent, name, mode, dev);
                },
                create: (path, mode) => {
                    mode = mode !== undefined ? mode : 438;
                    mode &= 4095;
                    mode |= 32768;
                    return FS.mknod(path, mode, 0);
                },
                mkdir: (path, mode) => {
                    mode = mode !== undefined ? mode : 511;
                    mode &= 511 | 512;
                    mode |= 16384;
                    return FS.mknod(path, mode, 0);
                },
                mkdirTree: (path, mode) => {
                    const dirs = path.split('/');
                    let d = '';
                    for (let i = 0; i < dirs.length; ++i) {
                        if (!dirs[i])
                            continue;
                        d += '/' + dirs[i];
                        try {
                            FS.mkdir(d, mode);
                        }
                        catch (e) {
                            if (e.errno != 20)
                                throw e;
                        }
                    }
                },
                mkdev: (path, mode, dev) => {
                    if (typeof dev === 'undefined') {
                        dev = mode;
                        mode = 438;
                    }
                    mode |= 8192;
                    return FS.mknod(path, mode, dev);
                },
                symlink: (oldpath, newpath) => {
                    if (!PATH_FS.resolve(oldpath)) {
                        throw new FS.ErrnoError(44);
                    }
                    const lookup = FS.lookupPath(newpath, { parent: true });
                    const parent = lookup.node;
                    if (!parent) {
                        throw new FS.ErrnoError(44);
                    }
                    const newname = PATH.basename(newpath);
                    const errCode = FS.mayCreate(parent, newname);
                    if (errCode) {
                        throw new FS.ErrnoError(errCode);
                    }
                    if (!parent.node_ops.symlink) {
                        throw new FS.ErrnoError(63);
                    }
                    return parent.node_ops.symlink(parent, newname, oldpath);
                },
                rename: (old_path, new_path) => {
                    const old_dirname = PATH.dirname(old_path);
                    const new_dirname = PATH.dirname(new_path);
                    const old_name = PATH.basename(old_path);
                    const new_name = PATH.basename(new_path);
                    let lookup;
                    let old_dir;
                    let new_dir;
                    lookup = FS.lookupPath(old_path, { parent: true });
                    old_dir = lookup.node;
                    lookup = FS.lookupPath(new_path, { parent: true });
                    new_dir = lookup.node;
                    if (!old_dir || !new_dir)
                        throw new FS.ErrnoError(44);
                    if (old_dir.mount !== new_dir.mount) {
                        throw new FS.ErrnoError(75);
                    }
                    const old_node = FS.lookupNode(old_dir, old_name);
                    let relative = PATH_FS.relative(old_path, new_dirname);
                    if (relative.charAt(0) !== '.') {
                        throw new FS.ErrnoError(28);
                    }
                    relative = PATH_FS.relative(new_path, old_dirname);
                    if (relative.charAt(0) !== '.') {
                        throw new FS.ErrnoError(55);
                    }
                    let new_node;
                    try {
                        new_node = FS.lookupNode(new_dir, new_name);
                    }
                    catch (e) { }
                    if (old_node === new_node) {
                        return;
                    }
                    const isdir = FS.isDir(old_node.mode);
                    let errCode = FS.mayDelete(old_dir, old_name, isdir);
                    if (errCode) {
                        throw new FS.ErrnoError(errCode);
                    }
                    errCode = new_node
                        ? FS.mayDelete(new_dir, new_name, isdir)
                        : FS.mayCreate(new_dir, new_name);
                    if (errCode) {
                        throw new FS.ErrnoError(errCode);
                    }
                    if (!old_dir.node_ops.rename) {
                        throw new FS.ErrnoError(63);
                    }
                    if (FS.isMountpoint(old_node) || (new_node && FS.isMountpoint(new_node))) {
                        throw new FS.ErrnoError(10);
                    }
                    if (new_dir !== old_dir) {
                        errCode = FS.nodePermissions(old_dir, 'w');
                        if (errCode) {
                            throw new FS.ErrnoError(errCode);
                        }
                    }
                    FS.hashRemoveNode(old_node);
                    try {
                        old_dir.node_ops.rename(old_node, new_dir, new_name);
                    }
                    catch (e) {
                        throw e;
                    }
                    finally {
                        FS.hashAddNode(old_node);
                    }
                },
                rmdir: path => {
                    const lookup = FS.lookupPath(path, { parent: true });
                    const parent = lookup.node;
                    const name = PATH.basename(path);
                    const node = FS.lookupNode(parent, name);
                    const errCode = FS.mayDelete(parent, name, true);
                    if (errCode) {
                        throw new FS.ErrnoError(errCode);
                    }
                    if (!parent.node_ops.rmdir) {
                        throw new FS.ErrnoError(63);
                    }
                    if (FS.isMountpoint(node)) {
                        throw new FS.ErrnoError(10);
                    }
                    parent.node_ops.rmdir(parent, name);
                    FS.destroyNode(node);
                },
                readdir: path => {
                    const lookup = FS.lookupPath(path, { follow: true });
                    const { node } = lookup;
                    if (!node.node_ops.readdir) {
                        throw new FS.ErrnoError(54);
                    }
                    return node.node_ops.readdir(node);
                },
                unlink: path => {
                    const lookup = FS.lookupPath(path, { parent: true });
                    const parent = lookup.node;
                    if (!parent) {
                        throw new FS.ErrnoError(44);
                    }
                    const name = PATH.basename(path);
                    const node = FS.lookupNode(parent, name);
                    const errCode = FS.mayDelete(parent, name, false);
                    if (errCode) {
                        throw new FS.ErrnoError(errCode);
                    }
                    if (!parent.node_ops.unlink) {
                        throw new FS.ErrnoError(63);
                    }
                    if (FS.isMountpoint(node)) {
                        throw new FS.ErrnoError(10);
                    }
                    parent.node_ops.unlink(parent, name);
                    FS.destroyNode(node);
                },
                readlink: path => {
                    const lookup = FS.lookupPath(path);
                    const link = lookup.node;
                    if (!link) {
                        throw new FS.ErrnoError(44);
                    }
                    if (!link.node_ops.readlink) {
                        throw new FS.ErrnoError(28);
                    }
                    return PATH_FS.resolve(FS.getPath(link.parent), link.node_ops.readlink(link));
                },
                stat: (path, dontFollow) => {
                    const lookup = FS.lookupPath(path, { follow: !dontFollow });
                    const { node } = lookup;
                    if (!node) {
                        throw new FS.ErrnoError(44);
                    }
                    if (!node.node_ops.getattr) {
                        throw new FS.ErrnoError(63);
                    }
                    return node.node_ops.getattr(node);
                },
                lstat: path => FS.stat(path, true),
                chmod: (path, mode, dontFollow) => {
                    let node;
                    if (typeof path === 'string') {
                        const lookup = FS.lookupPath(path, { follow: !dontFollow });
                        node = lookup.node;
                    }
                    else {
                        node = path;
                    }
                    if (!node.node_ops.setattr) {
                        throw new FS.ErrnoError(63);
                    }
                    node.node_ops.setattr(node, {
                        mode: (mode & 4095) | (node.mode & ~4095),
                        timestamp: Date.now(),
                    });
                },
                lchmod: (path, mode) => {
                    FS.chmod(path, mode, true);
                },
                fchmod: (fd, mode) => {
                    const stream = FS.getStreamChecked(fd);
                    FS.chmod(stream.node, mode);
                },
                chown: (path, uid, gid, dontFollow) => {
                    let node;
                    if (typeof path === 'string') {
                        const lookup = FS.lookupPath(path, { follow: !dontFollow });
                        node = lookup.node;
                    }
                    else {
                        node = path;
                    }
                    if (!node.node_ops.setattr) {
                        throw new FS.ErrnoError(63);
                    }
                    node.node_ops.setattr(node, { timestamp: Date.now() });
                },
                lchown: (path, uid, gid) => {
                    FS.chown(path, uid, gid, true);
                },
                fchown: (fd, uid, gid) => {
                    const stream = FS.getStreamChecked(fd);
                    FS.chown(stream.node, uid, gid);
                },
                truncate: (path, len) => {
                    if (len < 0) {
                        throw new FS.ErrnoError(28);
                    }
                    let node;
                    if (typeof path === 'string') {
                        const lookup = FS.lookupPath(path, { follow: true });
                        node = lookup.node;
                    }
                    else {
                        node = path;
                    }
                    if (!node.node_ops.setattr) {
                        throw new FS.ErrnoError(63);
                    }
                    if (FS.isDir(node.mode)) {
                        throw new FS.ErrnoError(31);
                    }
                    if (!FS.isFile(node.mode)) {
                        throw new FS.ErrnoError(28);
                    }
                    const errCode = FS.nodePermissions(node, 'w');
                    if (errCode) {
                        throw new FS.ErrnoError(errCode);
                    }
                    node.node_ops.setattr(node, { size: len, timestamp: Date.now() });
                },
                ftruncate: (fd, len) => {
                    const stream = FS.getStreamChecked(fd);
                    if ((stream.flags & 2097155) === 0) {
                        throw new FS.ErrnoError(28);
                    }
                    FS.truncate(stream.node, len);
                },
                utime: (path, atime, mtime) => {
                    const lookup = FS.lookupPath(path, { follow: true });
                    const { node } = lookup;
                    node.node_ops.setattr(node, { timestamp: Math.max(atime, mtime) });
                },
                open: (path, flags, mode) => {
                    if (path === '') {
                        throw new FS.ErrnoError(44);
                    }
                    flags = typeof flags === 'string' ? FS_modeStringToFlags(flags) : flags;
                    mode = typeof mode === 'undefined' ? 438 : mode;
                    if (flags & 64) {
                        mode = (mode & 4095) | 32768;
                    }
                    else {
                        mode = 0;
                    }
                    let node;
                    if (typeof path === 'object') {
                        node = path;
                    }
                    else {
                        path = PATH.normalize(path);
                        try {
                            const lookup = FS.lookupPath(path, { follow: !(flags & 131072) });
                            node = lookup.node;
                        }
                        catch (e) { }
                    }
                    let created = false;
                    if (flags & 64) {
                        if (node) {
                            if (flags & 128) {
                                throw new FS.ErrnoError(20);
                            }
                        }
                        else {
                            node = FS.mknod(path, mode, 0);
                            created = true;
                        }
                    }
                    if (!node) {
                        throw new FS.ErrnoError(44);
                    }
                    if (FS.isChrdev(node.mode)) {
                        flags &= ~512;
                    }
                    if (flags & 65536 && !FS.isDir(node.mode)) {
                        throw new FS.ErrnoError(54);
                    }
                    if (!created) {
                        const errCode = FS.mayOpen(node, flags);
                        if (errCode) {
                            throw new FS.ErrnoError(errCode);
                        }
                    }
                    if (flags & 512 && !created) {
                        FS.truncate(node, 0);
                    }
                    flags &= ~(128 | 512 | 131072);
                    const stream = FS.createStream({
                        node: node,
                        path: FS.getPath(node),
                        flags: flags,
                        seekable: true,
                        position: 0,
                        stream_ops: node.stream_ops,
                        ungotten: [],
                        error: false,
                    });
                    if (stream.stream_ops.open) {
                        stream.stream_ops.open(stream);
                    }
                    if (Module.logReadFiles && !(flags & 1)) {
                        if (!FS.readFiles)
                            FS.readFiles = {};
                        if (!(path in FS.readFiles)) {
                            FS.readFiles[path] = 1;
                        }
                    }
                    return stream;
                },
                close: stream => {
                    if (FS.isClosed(stream)) {
                        throw new FS.ErrnoError(8);
                    }
                    if (stream.getdents)
                        stream.getdents = null;
                    try {
                        if (stream.stream_ops.close) {
                            stream.stream_ops.close(stream);
                        }
                    }
                    catch (e) {
                        throw e;
                    }
                    finally {
                        FS.closeStream(stream.fd);
                    }
                    stream.fd = null;
                },
                isClosed: stream => stream.fd === null,
                llseek: (stream, offset, whence) => {
                    if (FS.isClosed(stream)) {
                        throw new FS.ErrnoError(8);
                    }
                    if (!stream.seekable || !stream.stream_ops.llseek) {
                        throw new FS.ErrnoError(70);
                    }
                    if (whence != 0 && whence != 1 && whence != 2) {
                        throw new FS.ErrnoError(28);
                    }
                    stream.position = stream.stream_ops.llseek(stream, offset, whence);
                    stream.ungotten = [];
                    return stream.position;
                },
                read: (stream, buffer, offset, length, position) => {
                    assert(offset >= 0);
                    if (length < 0 || position < 0) {
                        throw new FS.ErrnoError(28);
                    }
                    if (FS.isClosed(stream)) {
                        throw new FS.ErrnoError(8);
                    }
                    if ((stream.flags & 2097155) === 1) {
                        throw new FS.ErrnoError(8);
                    }
                    if (FS.isDir(stream.node.mode)) {
                        throw new FS.ErrnoError(31);
                    }
                    if (!stream.stream_ops.read) {
                        throw new FS.ErrnoError(28);
                    }
                    const seeking = typeof position !== 'undefined';
                    if (!seeking) {
                        position = stream.position;
                    }
                    else if (!stream.seekable) {
                        throw new FS.ErrnoError(70);
                    }
                    const bytesRead = stream.stream_ops.read(stream, buffer, offset, length, position);
                    if (!seeking)
                        stream.position += bytesRead;
                    return bytesRead;
                },
                write: (stream, buffer, offset, length, position, canOwn) => {
                    assert(offset >= 0);
                    if (length < 0 || position < 0) {
                        throw new FS.ErrnoError(28);
                    }
                    if (FS.isClosed(stream)) {
                        throw new FS.ErrnoError(8);
                    }
                    if ((stream.flags & 2097155) === 0) {
                        throw new FS.ErrnoError(8);
                    }
                    if (FS.isDir(stream.node.mode)) {
                        throw new FS.ErrnoError(31);
                    }
                    if (!stream.stream_ops.write) {
                        throw new FS.ErrnoError(28);
                    }
                    if (stream.seekable && stream.flags & 1024) {
                        FS.llseek(stream, 0, 2);
                    }
                    const seeking = typeof position !== 'undefined';
                    if (!seeking) {
                        position = stream.position;
                    }
                    else if (!stream.seekable) {
                        throw new FS.ErrnoError(70);
                    }
                    const bytesWritten = stream.stream_ops.write(stream, buffer, offset, length, position, canOwn);
                    if (!seeking)
                        stream.position += bytesWritten;
                    return bytesWritten;
                },
                allocate: (stream, offset, length) => {
                    if (FS.isClosed(stream)) {
                        throw new FS.ErrnoError(8);
                    }
                    if (offset < 0 || length <= 0) {
                        throw new FS.ErrnoError(28);
                    }
                    if ((stream.flags & 2097155) === 0) {
                        throw new FS.ErrnoError(8);
                    }
                    if (!FS.isFile(stream.node.mode) && !FS.isDir(stream.node.mode)) {
                        throw new FS.ErrnoError(43);
                    }
                    if (!stream.stream_ops.allocate) {
                        throw new FS.ErrnoError(138);
                    }
                    stream.stream_ops.allocate(stream, offset, length);
                },
                mmap: (stream, length, position, prot, flags) => {
                    if ((prot & 2) !== 0 && (flags & 2) === 0 && (stream.flags & 2097155) !== 2) {
                        throw new FS.ErrnoError(2);
                    }
                    if ((stream.flags & 2097155) === 1) {
                        throw new FS.ErrnoError(2);
                    }
                    if (!stream.stream_ops.mmap) {
                        throw new FS.ErrnoError(43);
                    }
                    return stream.stream_ops.mmap(stream, length, position, prot, flags);
                },
                msync: (stream, buffer, offset, length, mmapFlags) => {
                    assert(offset >= 0);
                    if (!stream.stream_ops.msync) {
                        return 0;
                    }
                    return stream.stream_ops.msync(stream, buffer, offset, length, mmapFlags);
                },
                munmap: stream => 0,
                ioctl: (stream, cmd, arg) => {
                    if (!stream.stream_ops.ioctl) {
                        throw new FS.ErrnoError(59);
                    }
                    return stream.stream_ops.ioctl(stream, cmd, arg);
                },
                readFile: (path, opts = {}) => {
                    opts.flags = opts.flags || 0;
                    opts.encoding = opts.encoding || 'binary';
                    if (opts.encoding !== 'utf8' && opts.encoding !== 'binary') {
                        throw new Error(`Invalid encoding type "${opts.encoding}"`);
                    }
                    let ret;
                    const stream = FS.open(path, opts.flags);
                    const stat = FS.stat(path);
                    const length = stat.size;
                    const buf = new Uint8Array(length);
                    FS.read(stream, buf, 0, length, 0);
                    if (opts.encoding === 'utf8') {
                        ret = UTF8ArrayToString(buf, 0);
                    }
                    else if (opts.encoding === 'binary') {
                        ret = buf;
                    }
                    FS.close(stream);
                    return ret;
                },
                writeFile: (path, data, opts = {}) => {
                    opts.flags = opts.flags || 577;
                    const stream = FS.open(path, opts.flags, opts.mode);
                    if (typeof data === 'string') {
                        const buf = new Uint8Array(lengthBytesUTF8(data) + 1);
                        const actualNumBytes = stringToUTF8Array(data, buf, 0, buf.length);
                        FS.write(stream, buf, 0, actualNumBytes, undefined, opts.canOwn);
                    }
                    else if (ArrayBuffer.isView(data)) {
                        FS.write(stream, data, 0, data.byteLength, undefined, opts.canOwn);
                    }
                    else {
                        throw new Error('Unsupported data type');
                    }
                    FS.close(stream);
                },
                cwd: () => FS.currentPath,
                chdir: path => {
                    const lookup = FS.lookupPath(path, { follow: true });
                    if (lookup.node === null) {
                        throw new FS.ErrnoError(44);
                    }
                    if (!FS.isDir(lookup.node.mode)) {
                        throw new FS.ErrnoError(54);
                    }
                    const errCode = FS.nodePermissions(lookup.node, 'x');
                    if (errCode) {
                        throw new FS.ErrnoError(errCode);
                    }
                    FS.currentPath = lookup.path;
                },
                createDefaultDirectories: () => {
                    FS.mkdir('/tmp');
                    FS.mkdir('/home');
                    FS.mkdir('/home/web_user');
                },
                createDefaultDevices: () => {
                    FS.mkdir('/dev');
                    FS.registerDevice(FS.makedev(1, 3), {
                        read: () => 0,
                        write: (stream, buffer, offset, length, pos) => length,
                    });
                    FS.mkdev('/dev/null', FS.makedev(1, 3));
                    TTY.register(FS.makedev(5, 0), TTY.default_tty_ops);
                    TTY.register(FS.makedev(6, 0), TTY.default_tty1_ops);
                    FS.mkdev('/dev/tty', FS.makedev(5, 0));
                    FS.mkdev('/dev/tty1', FS.makedev(6, 0));
                    const randomBuffer = new Uint8Array(1024);
                    let randomLeft = 0;
                    const randomByte = () => {
                        if (randomLeft === 0) {
                            randomLeft = randomFill(randomBuffer).byteLength;
                        }
                        return randomBuffer[--randomLeft];
                    };
                    FS.createDevice('/dev', 'random', randomByte);
                    FS.createDevice('/dev', 'urandom', randomByte);
                    FS.mkdir('/dev/shm');
                    FS.mkdir('/dev/shm/tmp');
                },
                createSpecialDirectories: () => {
                    FS.mkdir('/proc');
                    const proc_self = FS.mkdir('/proc/self');
                    FS.mkdir('/proc/self/fd');
                    FS.mount({
                        mount: () => {
                            const node = FS.createNode(proc_self, 'fd', 16384 | 511, 73);
                            node.node_ops = {
                                lookup: (parent, name) => {
                                    const fd = +name;
                                    const stream = FS.getStreamChecked(fd);
                                    const ret = {
                                        parent: null,
                                        mount: { mountpoint: 'fake' },
                                        node_ops: { readlink: () => stream.path },
                                    };
                                    ret.parent = ret;
                                    return ret;
                                },
                            };
                            return node;
                        },
                    }, {}, '/proc/self/fd');
                },
                createStandardStreams: () => {
                    if (Module.stdin) {
                        FS.createDevice('/dev', 'stdin', Module.stdin);
                    }
                    else {
                        FS.symlink('/dev/tty', '/dev/stdin');
                    }
                    if (Module.stdout) {
                        FS.createDevice('/dev', 'stdout', null, Module.stdout);
                    }
                    else {
                        FS.symlink('/dev/tty', '/dev/stdout');
                    }
                    if (Module.stderr) {
                        FS.createDevice('/dev', 'stderr', null, Module.stderr);
                    }
                    else {
                        FS.symlink('/dev/tty1', '/dev/stderr');
                    }
                    const stdin = FS.open('/dev/stdin', 0);
                    const stdout = FS.open('/dev/stdout', 1);
                    const stderr = FS.open('/dev/stderr', 1);
                    assert(stdin.fd === 0, `invalid handle for stdin (${stdin.fd})`);
                    assert(stdout.fd === 1, `invalid handle for stdout (${stdout.fd})`);
                    assert(stderr.fd === 2, `invalid handle for stderr (${stderr.fd})`);
                },
                ensureErrnoError: () => {
                    if (FS.ErrnoError)
                        return;
                    FS.ErrnoError = function ErrnoError(errno, node) {
                        this.name = 'ErrnoError';
                        this.node = node;
                        this.setErrno = function (errno) {
                            this.errno = errno;
                            for (const key in ERRNO_CODES) {
                                if (ERRNO_CODES[key] === errno) {
                                    this.code = key;
                                    break;
                                }
                            }
                        };
                        this.setErrno(errno);
                        this.message = ERRNO_MESSAGES[errno];
                        if (this.stack) {
                            Object.defineProperty(this, 'stack', {
                                value: new Error().stack,
                                writable: true,
                            });
                            this.stack = demangleAll(this.stack);
                        }
                    };
                    FS.ErrnoError.prototype = new Error();
                    FS.ErrnoError.prototype.constructor = FS.ErrnoError;
                    [44].forEach(code => {
                        FS.genericErrors[code] = new FS.ErrnoError(code);
                        FS.genericErrors[code].stack = '<generic error, no stack>';
                    });
                },
                staticInit: () => {
                    FS.ensureErrnoError();
                    FS.nameTable = new Array(4096);
                    FS.mount(MEMFS, {}, '/');
                    FS.createDefaultDirectories();
                    FS.createDefaultDevices();
                    FS.createSpecialDirectories();
                    FS.filesystems = { MEMFS: MEMFS };
                },
                init: (input, output, error) => {
                    assert(!FS.init.initialized, 'FS.init was previously called. If you want to initialize later with custom parameters, remove any earlier calls (note that one is automatically added to the generated code)');
                    FS.init.initialized = true;
                    FS.ensureErrnoError();
                    Module.stdin = input || Module.stdin;
                    Module.stdout = output || Module.stdout;
                    Module.stderr = error || Module.stderr;
                    FS.createStandardStreams();
                },
                quit: () => {
                    FS.init.initialized = false;
                    _fflush(0);
                    for (let i = 0; i < FS.streams.length; i++) {
                        const stream = FS.streams[i];
                        if (!stream) {
                            continue;
                        }
                        FS.close(stream);
                    }
                },
                findObject: (path, dontResolveLastLink) => {
                    const ret = FS.analyzePath(path, dontResolveLastLink);
                    if (!ret.exists) {
                        return null;
                    }
                    return ret.object;
                },
                analyzePath: (path, dontResolveLastLink) => {
                    try {
                        var lookup = FS.lookupPath(path, { follow: !dontResolveLastLink });
                        path = lookup.path;
                    }
                    catch (e) { }
                    const ret = {
                        isRoot: false,
                        exists: false,
                        error: 0,
                        name: null,
                        path: null,
                        object: null,
                        parentExists: false,
                        parentPath: null,
                        parentObject: null,
                    };
                    try {
                        var lookup = FS.lookupPath(path, { parent: true });
                        ret.parentExists = true;
                        ret.parentPath = lookup.path;
                        ret.parentObject = lookup.node;
                        ret.name = PATH.basename(path);
                        lookup = FS.lookupPath(path, { follow: !dontResolveLastLink });
                        ret.exists = true;
                        ret.path = lookup.path;
                        ret.object = lookup.node;
                        ret.name = lookup.node.name;
                        ret.isRoot = lookup.path === '/';
                    }
                    catch (e) {
                        ret.error = e.errno;
                    }
                    return ret;
                },
                createPath: (parent, path, canRead, canWrite) => {
                    parent = typeof parent === 'string' ? parent : FS.getPath(parent);
                    const parts = path.split('/').reverse();
                    while (parts.length) {
                        const part = parts.pop();
                        if (!part)
                            continue;
                        var current = PATH.join2(parent, part);
                        try {
                            FS.mkdir(current);
                        }
                        catch (e) { }
                        parent = current;
                    }
                    return current;
                },
                createFile: (parent, name, properties, canRead, canWrite) => {
                    const path = PATH.join2(typeof parent === 'string' ? parent : FS.getPath(parent), name);
                    const mode = FS_getMode(canRead, canWrite);
                    return FS.create(path, mode);
                },
                createDataFile: (parent, name, data, canRead, canWrite, canOwn) => {
                    let path = name;
                    if (parent) {
                        parent = typeof parent === 'string' ? parent : FS.getPath(parent);
                        path = name ? PATH.join2(parent, name) : parent;
                    }
                    const mode = FS_getMode(canRead, canWrite);
                    const node = FS.create(path, mode);
                    if (data) {
                        if (typeof data === 'string') {
                            const arr = new Array(data.length);
                            for (let i = 0, len = data.length; i < len; ++i)
                                arr[i] = data.charCodeAt(i);
                            data = arr;
                        }
                        FS.chmod(node, mode | 146);
                        const stream = FS.open(node, 577);
                        FS.write(stream, data, 0, data.length, 0, canOwn);
                        FS.close(stream);
                        FS.chmod(node, mode);
                    }
                    return node;
                },
                createDevice: (parent, name, input, output) => {
                    const path = PATH.join2(typeof parent === 'string' ? parent : FS.getPath(parent), name);
                    const mode = FS_getMode(!!input, !!output);
                    if (!FS.createDevice.major)
                        FS.createDevice.major = 64;
                    const dev = FS.makedev(FS.createDevice.major++, 0);
                    FS.registerDevice(dev, {
                        open: stream => {
                            stream.seekable = false;
                        },
                        close: stream => {
                            if (output && output.buffer && output.buffer.length) {
                                output(10);
                            }
                        },
                        read: (stream, buffer, offset, length, pos) => {
                            let bytesRead = 0;
                            for (let i = 0; i < length; i++) {
                                var result;
                                try {
                                    result = input();
                                }
                                catch (e) {
                                    throw new FS.ErrnoError(29);
                                }
                                if (result === undefined && bytesRead === 0) {
                                    throw new FS.ErrnoError(6);
                                }
                                if (result === null || result === undefined)
                                    break;
                                bytesRead++;
                                buffer[offset + i] = result;
                            }
                            if (bytesRead) {
                                stream.node.timestamp = Date.now();
                            }
                            return bytesRead;
                        },
                        write: (stream, buffer, offset, length, pos) => {
                            for (var i = 0; i < length; i++) {
                                try {
                                    output(buffer[offset + i]);
                                }
                                catch (e) {
                                    throw new FS.ErrnoError(29);
                                }
                            }
                            if (length) {
                                stream.node.timestamp = Date.now();
                            }
                            return i;
                        },
                    });
                    return FS.mkdev(path, mode, dev);
                },
                forceLoadFile: obj => {
                    if (obj.isDevice || obj.isFolder || obj.link || obj.contents)
                        return true;
                    if (typeof XMLHttpRequest !== 'undefined') {
                        throw new Error('Lazy loading should have been performed (contents set) in createLazyFile, but it was not. Lazy loading only works in web workers. Use --embed-file or --preload-file in emcc on the main thread.');
                    }
                    else if (read_) {
                        try {
                            obj.contents = intArrayFromString(read_(obj.url), true);
                            obj.usedBytes = obj.contents.length;
                        }
                        catch (e) {
                            throw new FS.ErrnoError(29);
                        }
                    }
                    else {
                        throw new Error('Cannot load without read() or XMLHttpRequest.');
                    }
                },
                createLazyFile: (parent, name, url, canRead, canWrite) => {
                    function LazyUint8Array() {
                        this.lengthKnown = false;
                        this.chunks = [];
                    }
                    LazyUint8Array.prototype.get = function LazyUint8Array_get(idx) {
                        if (idx > this.length - 1 || idx < 0) {
                            return undefined;
                        }
                        const chunkOffset = idx % this.chunkSize;
                        const chunkNum = (idx / this.chunkSize) | 0;
                        return this.getter(chunkNum)[chunkOffset];
                    };
                    LazyUint8Array.prototype.setDataGetter = function LazyUint8Array_setDataGetter(getter) {
                        this.getter = getter;
                    };
                    LazyUint8Array.prototype.cacheLength = function LazyUint8Array_cacheLength() {
                        const xhr = new XMLHttpRequest();
                        xhr.open('HEAD', url, false);
                        xhr.send(null);
                        if (!((xhr.status >= 200 && xhr.status < 300) || xhr.status === 304))
                            throw new Error("Couldn't load " + url + '. Status: ' + xhr.status);
                        let datalength = Number(xhr.getResponseHeader('Content-length'));
                        let header;
                        const hasByteServing = (header = xhr.getResponseHeader('Accept-Ranges')) && header === 'bytes';
                        const usesGzip = (header = xhr.getResponseHeader('Content-Encoding')) && header === 'gzip';
                        let chunkSize = 1024 * 1024;
                        if (!hasByteServing)
                            chunkSize = datalength;
                        const doXHR = (from, to) => {
                            if (from > to)
                                throw new Error('invalid range (' + from + ', ' + to + ') or no bytes requested!');
                            if (to > datalength - 1)
                                throw new Error('only ' + datalength + ' bytes available! programmer error!');
                            const xhr = new XMLHttpRequest();
                            xhr.open('GET', url, false);
                            if (datalength !== chunkSize)
                                xhr.setRequestHeader('Range', 'bytes=' + from + '-' + to);
                            xhr.responseType = 'arraybuffer';
                            if (xhr.overrideMimeType) {
                                xhr.overrideMimeType('text/plain; charset=x-user-defined');
                            }
                            xhr.send(null);
                            if (!((xhr.status >= 200 && xhr.status < 300) || xhr.status === 304))
                                throw new Error("Couldn't load " + url + '. Status: ' + xhr.status);
                            if (xhr.response !== undefined) {
                                return new Uint8Array(xhr.response || []);
                            }
                            return intArrayFromString(xhr.responseText || '', true);
                        };
                        const lazyArray = this;
                        lazyArray.setDataGetter(chunkNum => {
                            const start = chunkNum * chunkSize;
                            let end = (chunkNum + 1) * chunkSize - 1;
                            end = Math.min(end, datalength - 1);
                            if (typeof lazyArray.chunks[chunkNum] === 'undefined') {
                                lazyArray.chunks[chunkNum] = doXHR(start, end);
                            }
                            if (typeof lazyArray.chunks[chunkNum] === 'undefined')
                                throw new Error('doXHR failed!');
                            return lazyArray.chunks[chunkNum];
                        });
                        if (usesGzip || !datalength) {
                            chunkSize = datalength = 1;
                            datalength = this.getter(0).length;
                            chunkSize = datalength;
                            out('LazyFiles on gzip forces download of the whole file when length is accessed');
                        }
                        this._length = datalength;
                        this._chunkSize = chunkSize;
                        this.lengthKnown = true;
                    };
                    if (typeof XMLHttpRequest !== 'undefined') {
                        if (!ENVIRONMENT_IS_WORKER)
                            throw 'Cannot do synchronous binary XHRs outside webworkers in modern browsers. Use --embed-file or --preload-file in emcc';
                        const lazyArray = new LazyUint8Array();
                        Object.defineProperties(lazyArray, {
                            length: {
                                get: function () {
                                    if (!this.lengthKnown) {
                                        this.cacheLength();
                                    }
                                    return this._length;
                                },
                            },
                            chunkSize: {
                                get: function () {
                                    if (!this.lengthKnown) {
                                        this.cacheLength();
                                    }
                                    return this._chunkSize;
                                },
                            },
                        });
                        var properties = { isDevice: false, contents: lazyArray };
                    }
                    else {
                        var properties = { isDevice: false, url: url };
                    }
                    const node = FS.createFile(parent, name, properties, canRead, canWrite);
                    if (properties.contents) {
                        node.contents = properties.contents;
                    }
                    else if (properties.url) {
                        node.contents = null;
                        node.url = properties.url;
                    }
                    Object.defineProperties(node, {
                        usedBytes: {
                            get: function () {
                                return this.contents.length;
                            },
                        },
                    });
                    const stream_ops = {};
                    const keys = Object.keys(node.stream_ops);
                    keys.forEach(key => {
                        const fn = node.stream_ops[key];
                        stream_ops[key] = function forceLoadLazyFile() {
                            FS.forceLoadFile(node);
                            return fn.apply(null, arguments);
                        };
                    });
                    function writeChunks(stream, buffer, offset, length, position) {
                        const { contents } = stream.node;
                        if (position >= contents.length)
                            return 0;
                        const size = Math.min(contents.length - position, length);
                        assert(size >= 0);
                        if (contents.slice) {
                            for (var i = 0; i < size; i++) {
                                buffer[offset + i] = contents[position + i];
                            }
                        }
                        else {
                            for (var i = 0; i < size; i++) {
                                buffer[offset + i] = contents.get(position + i);
                            }
                        }
                        return size;
                    }
                    stream_ops.read = (stream, buffer, offset, length, position) => {
                        FS.forceLoadFile(node);
                        return writeChunks(stream, buffer, offset, length, position);
                    };
                    stream_ops.mmap = (stream, length, position, prot, flags) => {
                        FS.forceLoadFile(node);
                        const ptr = mmapAlloc(length);
                        if (!ptr) {
                            throw new FS.ErrnoError(48);
                        }
                        writeChunks(stream, HEAP8, ptr, length, position);
                        return { ptr: ptr, allocated: true };
                    };
                    node.stream_ops = stream_ops;
                    return node;
                },
                absolutePath: () => {
                    abort('FS.absolutePath has been removed; use PATH_FS.resolve instead');
                },
                createFolder: () => {
                    abort('FS.createFolder has been removed; use FS.mkdir instead');
                },
                createLink: () => {
                    abort('FS.createLink has been removed; use FS.symlink instead');
                },
                joinPath: () => {
                    abort('FS.joinPath has been removed; use PATH.join instead');
                },
                mmapAlloc: () => {
                    abort('FS.mmapAlloc has been replaced by the top level function mmapAlloc');
                },
                standardizePath: () => {
                    abort('FS.standardizePath has been removed; use PATH.normalize instead');
                },
            };
            var SYSCALLS = {
                DEFAULT_POLLMASK: 5,
                calculateAt: function (dirfd, path, allowEmpty) {
                    if (PATH.isAbs(path)) {
                        return path;
                    }
                    let dir;
                    if (dirfd === -100) {
                        dir = FS.cwd();
                    }
                    else {
                        const dirstream = SYSCALLS.getStreamFromFD(dirfd);
                        dir = dirstream.path;
                    }
                    if (path.length == 0) {
                        if (!allowEmpty) {
                            throw new FS.ErrnoError(44);
                        }
                        return dir;
                    }
                    return PATH.join2(dir, path);
                },
                doStat: function (func, path, buf) {
                    try {
                        var stat = func(path);
                    }
                    catch (e) {
                        if (e && e.node && PATH.normalize(path) !== PATH.normalize(FS.getPath(e.node))) {
                            return -54;
                        }
                        throw e;
                    }
                    HEAP32[buf >> 2] = stat.dev;
                    HEAP32[(buf + 4) >> 2] = stat.mode;
                    HEAPU32[(buf + 8) >> 2] = stat.nlink;
                    HEAP32[(buf + 12) >> 2] = stat.uid;
                    HEAP32[(buf + 16) >> 2] = stat.gid;
                    HEAP32[(buf + 20) >> 2] = stat.rdev;
                    (tempI64 = [
                        stat.size >>> 0,
                        ((tempDouble = stat.size),
                            +Math.abs(tempDouble) >= 1
                                ? tempDouble > 0
                                    ? +Math.floor(tempDouble / 4294967296) >>> 0
                                    : ~~+Math.ceil((tempDouble - +(~~tempDouble >>> 0)) / 4294967296) >>> 0
                                : 0),
                    ]),
                        (HEAP32[(buf + 24) >> 2] = tempI64[0]),
                        (HEAP32[(buf + 28) >> 2] = tempI64[1]);
                    HEAP32[(buf + 32) >> 2] = 4096;
                    HEAP32[(buf + 36) >> 2] = stat.blocks;
                    const atime = stat.atime.getTime();
                    const mtime = stat.mtime.getTime();
                    const ctime = stat.ctime.getTime();
                    (tempI64 = [
                        Math.floor(atime / 1e3) >>> 0,
                        ((tempDouble = Math.floor(atime / 1e3)),
                            +Math.abs(tempDouble) >= 1
                                ? tempDouble > 0
                                    ? +Math.floor(tempDouble / 4294967296) >>> 0
                                    : ~~+Math.ceil((tempDouble - +(~~tempDouble >>> 0)) / 4294967296) >>> 0
                                : 0),
                    ]),
                        (HEAP32[(buf + 40) >> 2] = tempI64[0]),
                        (HEAP32[(buf + 44) >> 2] = tempI64[1]);
                    HEAPU32[(buf + 48) >> 2] = (atime % 1e3) * 1e3;
                    (tempI64 = [
                        Math.floor(mtime / 1e3) >>> 0,
                        ((tempDouble = Math.floor(mtime / 1e3)),
                            +Math.abs(tempDouble) >= 1
                                ? tempDouble > 0
                                    ? +Math.floor(tempDouble / 4294967296) >>> 0
                                    : ~~+Math.ceil((tempDouble - +(~~tempDouble >>> 0)) / 4294967296) >>> 0
                                : 0),
                    ]),
                        (HEAP32[(buf + 56) >> 2] = tempI64[0]),
                        (HEAP32[(buf + 60) >> 2] = tempI64[1]);
                    HEAPU32[(buf + 64) >> 2] = (mtime % 1e3) * 1e3;
                    (tempI64 = [
                        Math.floor(ctime / 1e3) >>> 0,
                        ((tempDouble = Math.floor(ctime / 1e3)),
                            +Math.abs(tempDouble) >= 1
                                ? tempDouble > 0
                                    ? +Math.floor(tempDouble / 4294967296) >>> 0
                                    : ~~+Math.ceil((tempDouble - +(~~tempDouble >>> 0)) / 4294967296) >>> 0
                                : 0),
                    ]),
                        (HEAP32[(buf + 72) >> 2] = tempI64[0]),
                        (HEAP32[(buf + 76) >> 2] = tempI64[1]);
                    HEAPU32[(buf + 80) >> 2] = (ctime % 1e3) * 1e3;
                    (tempI64 = [
                        stat.ino >>> 0,
                        ((tempDouble = stat.ino),
                            +Math.abs(tempDouble) >= 1
                                ? tempDouble > 0
                                    ? +Math.floor(tempDouble / 4294967296) >>> 0
                                    : ~~+Math.ceil((tempDouble - +(~~tempDouble >>> 0)) / 4294967296) >>> 0
                                : 0),
                    ]),
                        (HEAP32[(buf + 88) >> 2] = tempI64[0]),
                        (HEAP32[(buf + 92) >> 2] = tempI64[1]);
                    return 0;
                },
                doMsync: function (addr, stream, len, flags, offset) {
                    if (!FS.isFile(stream.node.mode)) {
                        throw new FS.ErrnoError(43);
                    }
                    if (flags & 2) {
                        return 0;
                    }
                    const buffer = HEAPU8.slice(addr, addr + len);
                    FS.msync(stream, buffer, offset, len, flags);
                },
                varargs: undefined,
                get() {
                    assert(SYSCALLS.varargs != undefined);
                    SYSCALLS.varargs += 4;
                    const ret = HEAP32[(SYSCALLS.varargs - 4) >> 2];
                    return ret;
                },
                getStr(ptr) {
                    const ret = UTF8ToString(ptr);
                    return ret;
                },
                getStreamFromFD: function (fd) {
                    const stream = FS.getStreamChecked(fd);
                    return stream;
                },
            };
            function ___syscall_fcntl64(fd, cmd, varargs) {
                SYSCALLS.varargs = varargs;
                try {
                    const stream = SYSCALLS.getStreamFromFD(fd);
                    switch (cmd) {
                        case 0: {
                            var arg = SYSCALLS.get();
                            if (arg < 0) {
                                return -28;
                            }
                            let newStream;
                            newStream = FS.createStream(stream, arg);
                            return newStream.fd;
                        }
                        case 1:
                        case 2:
                            return 0;
                        case 3:
                            return stream.flags;
                        case 4: {
                            var arg = SYSCALLS.get();
                            stream.flags |= arg;
                            return 0;
                        }
                        case 5: {
                            var arg = SYSCALLS.get();
                            const offset = 0;
                            HEAP16[(arg + offset) >> 1] = 2;
                            return 0;
                        }
                        case 6:
                        case 7:
                            return 0;
                        case 16:
                        case 8:
                            return -28;
                        case 9:
                            setErrNo(28);
                            return -1;
                        default: {
                            return -28;
                        }
                    }
                }
                catch (e) {
                    if (typeof FS === 'undefined' || !(e.name === 'ErrnoError'))
                        throw e;
                    return -e.errno;
                }
            }
            function ___syscall_openat(dirfd, path, flags, varargs) {
                SYSCALLS.varargs = varargs;
                try {
                    path = SYSCALLS.getStr(path);
                    path = SYSCALLS.calculateAt(dirfd, path);
                    const mode = varargs ? SYSCALLS.get() : 0;
                    return FS.open(path, flags, mode).fd;
                }
                catch (e) {
                    if (typeof FS === 'undefined' || !(e.name === 'ErrnoError'))
                        throw e;
                    return -e.errno;
                }
            }
            const nowIsMonotonic = true;
            const __emscripten_get_now_is_monotonic = () => nowIsMonotonic;
            function convertI32PairToI53Checked(lo, hi) {
                assert(lo == lo >>> 0 || lo == (lo | 0));
                assert(hi === (hi | 0));
                return (hi + 2097152) >>> 0 < 4194305 - !!lo ? (lo >>> 0) + hi * 4294967296 : NaN;
            }
            function __gmtime_js(time_low, time_high, tmPtr) {
                const time = convertI32PairToI53Checked(time_low, time_high);
                const date = new Date(time * 1e3);
                HEAP32[tmPtr >> 2] = date.getUTCSeconds();
                HEAP32[(tmPtr + 4) >> 2] = date.getUTCMinutes();
                HEAP32[(tmPtr + 8) >> 2] = date.getUTCHours();
                HEAP32[(tmPtr + 12) >> 2] = date.getUTCDate();
                HEAP32[(tmPtr + 16) >> 2] = date.getUTCMonth();
                HEAP32[(tmPtr + 20) >> 2] = date.getUTCFullYear() - 1900;
                HEAP32[(tmPtr + 24) >> 2] = date.getUTCDay();
                const start = Date.UTC(date.getUTCFullYear(), 0, 1, 0, 0, 0, 0);
                const yday = ((date.getTime() - start) / (1e3 * 60 * 60 * 24)) | 0;
                HEAP32[(tmPtr + 28) >> 2] = yday;
            }
            const isLeapYear = year => year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
            const MONTH_DAYS_LEAP_CUMULATIVE = [0, 31, 60, 91, 121, 152, 182, 213, 244, 274, 305, 335];
            const MONTH_DAYS_REGULAR_CUMULATIVE = [0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334];
            const ydayFromDate = date => {
                const leap = isLeapYear(date.getFullYear());
                const monthDaysCumulative = leap ? MONTH_DAYS_LEAP_CUMULATIVE : MONTH_DAYS_REGULAR_CUMULATIVE;
                const yday = monthDaysCumulative[date.getMonth()] + date.getDate() - 1;
                return yday;
            };
            function __localtime_js(time_low, time_high, tmPtr) {
                const time = convertI32PairToI53Checked(time_low, time_high);
                const date = new Date(time * 1e3);
                HEAP32[tmPtr >> 2] = date.getSeconds();
                HEAP32[(tmPtr + 4) >> 2] = date.getMinutes();
                HEAP32[(tmPtr + 8) >> 2] = date.getHours();
                HEAP32[(tmPtr + 12) >> 2] = date.getDate();
                HEAP32[(tmPtr + 16) >> 2] = date.getMonth();
                HEAP32[(tmPtr + 20) >> 2] = date.getFullYear() - 1900;
                HEAP32[(tmPtr + 24) >> 2] = date.getDay();
                const yday = ydayFromDate(date) | 0;
                HEAP32[(tmPtr + 28) >> 2] = yday;
                HEAP32[(tmPtr + 36) >> 2] = -(date.getTimezoneOffset() * 60);
                const start = new Date(date.getFullYear(), 0, 1);
                const summerOffset = new Date(date.getFullYear(), 6, 1).getTimezoneOffset();
                const winterOffset = start.getTimezoneOffset();
                const dst = (summerOffset != winterOffset &&
                    date.getTimezoneOffset() == Math.min(winterOffset, summerOffset)) | 0;
                HEAP32[(tmPtr + 32) >> 2] = dst;
            }
            const stringToUTF8 = (str, outPtr, maxBytesToWrite) => {
                assert(typeof maxBytesToWrite === 'number', 'stringToUTF8(str, outPtr, maxBytesToWrite) is missing the third parameter that specifies the length of the output buffer!');
                return stringToUTF8Array(str, HEAPU8, outPtr, maxBytesToWrite);
            };
            const stringToNewUTF8 = str => {
                const size = lengthBytesUTF8(str) + 1;
                const ret = _malloc(size);
                if (ret)
                    stringToUTF8(str, ret, size);
                return ret;
            };
            const __tzset_js = (timezone, daylight, tzname) => {
                const currentYear = new Date().getFullYear();
                const winter = new Date(currentYear, 0, 1);
                const summer = new Date(currentYear, 6, 1);
                const winterOffset = winter.getTimezoneOffset();
                const summerOffset = summer.getTimezoneOffset();
                const stdTimezoneOffset = Math.max(winterOffset, summerOffset);
                HEAPU32[timezone >> 2] = stdTimezoneOffset * 60;
                HEAP32[daylight >> 2] = Number(winterOffset != summerOffset);
                function extractZone(date) {
                    const match = date.toTimeString().match(/\(([A-Za-z ]+)\)$/);
                    return match ? match[1] : 'GMT';
                }
                const winterName = extractZone(winter);
                const summerName = extractZone(summer);
                const winterNamePtr = stringToNewUTF8(winterName);
                const summerNamePtr = stringToNewUTF8(summerName);
                if (summerOffset < winterOffset) {
                    HEAPU32[tzname >> 2] = winterNamePtr;
                    HEAPU32[(tzname + 4) >> 2] = summerNamePtr;
                }
                else {
                    HEAPU32[tzname >> 2] = summerNamePtr;
                    HEAPU32[(tzname + 4) >> 2] = winterNamePtr;
                }
            };
            const _abort = () => {
                abort('native code called abort()');
            };
            function _emscripten_date_now() {
                return Date.now();
            }
            let _emscripten_get_now;
            _emscripten_get_now = () => performance.now();
            const _emscripten_memcpy_big = (dest, src, num) => HEAPU8.copyWithin(dest, src, src + num);
            const getHeapMax = () => 2147483648;
            const growMemory = size => {
                const b = wasmMemory.buffer;
                const pages = (size - b.byteLength + 65535) >>> 16;
                try {
                    wasmMemory.grow(pages);
                    updateMemoryViews();
                    return 1;
                }
                catch (e) {
                    err(`growMemory: Attempted to grow heap from ${b.byteLength} bytes to ${size} bytes, but got error: ${e}`);
                }
            };
            const _emscripten_resize_heap = requestedSize => {
                const oldSize = HEAPU8.length;
                requestedSize >>>= 0;
                assert(requestedSize > oldSize);
                const maxHeapSize = getHeapMax();
                if (requestedSize > maxHeapSize) {
                    err(`Cannot enlarge memory, asked to go up to ${requestedSize} bytes, but the limit is ${maxHeapSize} bytes!`);
                    return false;
                }
                const alignUp = (x, multiple) => x + ((multiple - (x % multiple)) % multiple);
                for (let cutDown = 1; cutDown <= 4; cutDown *= 2) {
                    let overGrownHeapSize = oldSize * (1 + 0.2 / cutDown);
                    overGrownHeapSize = Math.min(overGrownHeapSize, requestedSize + 100663296);
                    var newSize = Math.min(maxHeapSize, alignUp(Math.max(requestedSize, overGrownHeapSize), 65536));
                    const replacement = growMemory(newSize);
                    if (replacement) {
                        return true;
                    }
                }
                err(`Failed to grow the heap from ${oldSize} bytes to ${newSize} bytes, not enough memory!`);
                return false;
            };
            const ENV = {};
            const getExecutableName = () => thisProgram || './this.program';
            var getEnvStrings = () => {
                if (!getEnvStrings.strings) {
                    const lang = ((typeof navigator === 'object' && navigator.languages && navigator.languages[0]) ||
                        'C').replace('-', '_') + '.UTF-8';
                    const env = {
                        USER: 'web_user',
                        LOGNAME: 'web_user',
                        PATH: '/',
                        PWD: '/',
                        HOME: '/home/web_user',
                        LANG: lang,
                        _: getExecutableName(),
                    };
                    for (var x in ENV) {
                        if (ENV[x] === undefined)
                            delete env[x];
                        else
                            env[x] = ENV[x];
                    }
                    const strings = [];
                    for (var x in env) {
                        strings.push(`${x}=${env[x]}`);
                    }
                    getEnvStrings.strings = strings;
                }
                return getEnvStrings.strings;
            };
            const stringToAscii = (str, buffer) => {
                for (let i = 0; i < str.length; ++i) {
                    assert(str.charCodeAt(i) === (str.charCodeAt(i) & 255));
                    HEAP8[buffer++ >> 0] = str.charCodeAt(i);
                }
                HEAP8[buffer >> 0] = 0;
            };
            const _environ_get = (__environ, environ_buf) => {
                let bufSize = 0;
                getEnvStrings().forEach(function (string, i) {
                    const ptr = environ_buf + bufSize;
                    HEAPU32[(__environ + i * 4) >> 2] = ptr;
                    stringToAscii(string, ptr);
                    bufSize += string.length + 1;
                });
                return 0;
            };
            const _environ_sizes_get = (penviron_count, penviron_buf_size) => {
                const strings = getEnvStrings();
                HEAPU32[penviron_count >> 2] = strings.length;
                let bufSize = 0;
                strings.forEach(function (string) {
                    bufSize += string.length + 1;
                });
                HEAPU32[penviron_buf_size >> 2] = bufSize;
                return 0;
            };
            function _fd_close(fd) {
                try {
                    const stream = SYSCALLS.getStreamFromFD(fd);
                    FS.close(stream);
                    return 0;
                }
                catch (e) {
                    if (typeof FS === 'undefined' || !(e.name === 'ErrnoError'))
                        throw e;
                    return e.errno;
                }
            }
            function _fd_fdstat_get(fd, pbuf) {
                try {
                    const rightsBase = 0;
                    const rightsInheriting = 0;
                    const flags = 0;
                    {
                        const stream = SYSCALLS.getStreamFromFD(fd);
                        var type = stream.tty ? 2 : FS.isDir(stream.mode) ? 3 : FS.isLink(stream.mode) ? 7 : 4;
                    }
                    HEAP8[pbuf >> 0] = type;
                    HEAP16[(pbuf + 2) >> 1] = flags;
                    (tempI64 = [
                        rightsBase >>> 0,
                        ((tempDouble = rightsBase),
                            +Math.abs(tempDouble) >= 1
                                ? tempDouble > 0
                                    ? +Math.floor(tempDouble / 4294967296) >>> 0
                                    : ~~+Math.ceil((tempDouble - +(~~tempDouble >>> 0)) / 4294967296) >>> 0
                                : 0),
                    ]),
                        (HEAP32[(pbuf + 8) >> 2] = tempI64[0]),
                        (HEAP32[(pbuf + 12) >> 2] = tempI64[1]);
                    (tempI64 = [
                        rightsInheriting >>> 0,
                        ((tempDouble = rightsInheriting),
                            +Math.abs(tempDouble) >= 1
                                ? tempDouble > 0
                                    ? +Math.floor(tempDouble / 4294967296) >>> 0
                                    : ~~+Math.ceil((tempDouble - +(~~tempDouble >>> 0)) / 4294967296) >>> 0
                                : 0),
                    ]),
                        (HEAP32[(pbuf + 16) >> 2] = tempI64[0]),
                        (HEAP32[(pbuf + 20) >> 2] = tempI64[1]);
                    return 0;
                }
                catch (e) {
                    if (typeof FS === 'undefined' || !(e.name === 'ErrnoError'))
                        throw e;
                    return e.errno;
                }
            }
            const doReadv = (stream, iov, iovcnt, offset) => {
                let ret = 0;
                for (let i = 0; i < iovcnt; i++) {
                    const ptr = HEAPU32[iov >> 2];
                    const len = HEAPU32[(iov + 4) >> 2];
                    iov += 8;
                    const curr = FS.read(stream, HEAP8, ptr, len, offset);
                    if (curr < 0)
                        return -1;
                    ret += curr;
                    if (curr < len)
                        break;
                    if (typeof offset !== 'undefined') {
                        offset += curr;
                    }
                }
                return ret;
            };
            function _fd_read(fd, iov, iovcnt, pnum) {
                try {
                    const stream = SYSCALLS.getStreamFromFD(fd);
                    const num = doReadv(stream, iov, iovcnt);
                    HEAPU32[pnum >> 2] = num;
                    return 0;
                }
                catch (e) {
                    if (typeof FS === 'undefined' || !(e.name === 'ErrnoError'))
                        throw e;
                    return e.errno;
                }
            }
            function _fd_seek(fd, offset_low, offset_high, whence, newOffset) {
                const offset = convertI32PairToI53Checked(offset_low, offset_high);
                try {
                    if (isNaN(offset))
                        return 61;
                    const stream = SYSCALLS.getStreamFromFD(fd);
                    FS.llseek(stream, offset, whence);
                    (tempI64 = [
                        stream.position >>> 0,
                        ((tempDouble = stream.position),
                            +Math.abs(tempDouble) >= 1
                                ? tempDouble > 0
                                    ? +Math.floor(tempDouble / 4294967296) >>> 0
                                    : ~~+Math.ceil((tempDouble - +(~~tempDouble >>> 0)) / 4294967296) >>> 0
                                : 0),
                    ]),
                        (HEAP32[newOffset >> 2] = tempI64[0]),
                        (HEAP32[(newOffset + 4) >> 2] = tempI64[1]);
                    if (stream.getdents && offset === 0 && whence === 0)
                        stream.getdents = null;
                    return 0;
                }
                catch (e) {
                    if (typeof FS === 'undefined' || !(e.name === 'ErrnoError'))
                        throw e;
                    return e.errno;
                }
            }
            const doWritev = (stream, iov, iovcnt, offset) => {
                let ret = 0;
                for (let i = 0; i < iovcnt; i++) {
                    const ptr = HEAPU32[iov >> 2];
                    const len = HEAPU32[(iov + 4) >> 2];
                    iov += 8;
                    const curr = FS.write(stream, HEAP8, ptr, len, offset);
                    if (curr < 0)
                        return -1;
                    ret += curr;
                    if (typeof offset !== 'undefined') {
                        offset += curr;
                    }
                }
                return ret;
            };
            function _fd_write(fd, iov, iovcnt, pnum) {
                try {
                    const stream = SYSCALLS.getStreamFromFD(fd);
                    const num = doWritev(stream, iov, iovcnt);
                    HEAPU32[pnum >> 2] = num;
                    return 0;
                }
                catch (e) {
                    if (typeof FS === 'undefined' || !(e.name === 'ErrnoError'))
                        throw e;
                    return e.errno;
                }
            }
            function getCFunc(ident) {
                const func = Module['_' + ident];
                assert(func, 'Cannot call unknown function ' + ident + ', make sure it is exported');
                return func;
            }
            const writeArrayToMemory = (array, buffer) => {
                assert(array.length >= 0, 'writeArrayToMemory array must have a length (should be an array or typed array)');
                HEAP8.set(array, buffer);
            };
            const stringToUTF8OnStack = str => {
                const size = lengthBytesUTF8(str) + 1;
                const ret = stackAlloc(size);
                stringToUTF8(str, ret, size);
                return ret;
            };
            const ccall = function (ident, returnType, argTypes, args, opts) {
                const toC = {
                    string: str => {
                        let ret = 0;
                        if (str !== null && str !== undefined && str !== 0) {
                            ret = stringToUTF8OnStack(str);
                        }
                        return ret;
                    },
                    array: arr => {
                        const ret = stackAlloc(arr.length);
                        writeArrayToMemory(arr, ret);
                        return ret;
                    },
                };
                function convertReturnValue(ret) {
                    if (returnType === 'string') {
                        return UTF8ToString(ret);
                    }
                    if (returnType === 'boolean')
                        return Boolean(ret);
                    return ret;
                }
                const func = getCFunc(ident);
                const cArgs = [];
                let stack = 0;
                assert(returnType !== 'array', 'Return type should not be "array".');
                if (args) {
                    for (let i = 0; i < args.length; i++) {
                        const converter = toC[argTypes[i]];
                        if (converter) {
                            if (stack === 0)
                                stack = stackSave();
                            cArgs[i] = converter(args[i]);
                        }
                        else {
                            cArgs[i] = args[i];
                        }
                    }
                }
                let ret = func.apply(null, cArgs);
                function onDone(ret) {
                    if (stack !== 0)
                        stackRestore(stack);
                    return convertReturnValue(ret);
                }
                ret = onDone(ret);
                return ret;
            };
            function uleb128Encode(n, target) {
                assert(n < 16384);
                if (n < 128) {
                    target.push(n);
                }
                else {
                    target.push(n % 128 | 128, n >> 7);
                }
            }
            function sigToWasmTypes(sig) {
                assert(!sig.includes('j'), 'i64 not permitted in function signatures when WASM_BIGINT is disabled');
                const typeNames = { i: 'i32', j: 'i64', f: 'f32', d: 'f64', p: 'i32' };
                const type = {
                    parameters: [],
                    results: sig[0] == 'v' ? [] : [typeNames[sig[0]]],
                };
                for (let i = 1; i < sig.length; ++i) {
                    assert(sig[i] in typeNames, 'invalid signature char: ' + sig[i]);
                    type.parameters.push(typeNames[sig[i]]);
                }
                return type;
            }
            function generateFuncType(sig, target) {
                const sigRet = sig.slice(0, 1);
                const sigParam = sig.slice(1);
                const typeCodes = { i: 127, p: 127, j: 126, f: 125, d: 124 };
                target.push(96);
                uleb128Encode(sigParam.length, target);
                for (let i = 0; i < sigParam.length; ++i) {
                    assert(sigParam[i] in typeCodes, 'invalid signature char: ' + sigParam[i]);
                    target.push(typeCodes[sigParam[i]]);
                }
                if (sigRet == 'v') {
                    target.push(0);
                }
                else {
                    target.push(1, typeCodes[sigRet]);
                }
            }
            function convertJsFunctionToWasm(func, sig) {
                assert(!sig.includes('j'), 'i64 not permitted in function signatures when WASM_BIGINT is disabled');
                if (typeof WebAssembly.Function === 'function') {
                    return new WebAssembly.Function(sigToWasmTypes(sig), func);
                }
                const typeSectionBody = [1];
                generateFuncType(sig, typeSectionBody);
                const bytes = [0, 97, 115, 109, 1, 0, 0, 0, 1];
                uleb128Encode(typeSectionBody.length, bytes);
                bytes.push.apply(bytes, typeSectionBody);
                bytes.push(2, 7, 1, 1, 101, 1, 102, 0, 0, 7, 5, 1, 1, 102, 0, 0);
                const module = new WebAssembly.Module(new Uint8Array(bytes));
                const instance = new WebAssembly.Instance(module, { e: { f: func } });
                const wrappedFunc = instance.exports.f;
                return wrappedFunc;
            }
            const wasmTableMirror = [];
            const getWasmTableEntry = funcPtr => {
                let func = wasmTableMirror[funcPtr];
                if (!func) {
                    if (funcPtr >= wasmTableMirror.length)
                        wasmTableMirror.length = funcPtr + 1;
                    wasmTableMirror[funcPtr] = func = wasmTable.get(funcPtr);
                }
                assert(wasmTable.get(funcPtr) == func, 'JavaScript-side Wasm function table mirror is out of date!');
                return func;
            };
            function updateTableMap(offset, count) {
                if (functionsInTableMap) {
                    for (let i = offset; i < offset + count; i++) {
                        const item = getWasmTableEntry(i);
                        if (item) {
                            functionsInTableMap.set(item, i);
                        }
                    }
                }
            }
            var functionsInTableMap = undefined;
            function getFunctionAddress(func) {
                if (!functionsInTableMap) {
                    functionsInTableMap = new WeakMap();
                    updateTableMap(0, wasmTable.length);
                }
                return functionsInTableMap.get(func) || 0;
            }
            const freeTableIndexes = [];
            function getEmptyTableSlot() {
                if (freeTableIndexes.length) {
                    return freeTableIndexes.pop();
                }
                try {
                    wasmTable.grow(1);
                }
                catch (err) {
                    if (!(err instanceof RangeError)) {
                        throw err;
                    }
                    throw 'Unable to grow wasm table. Set ALLOW_TABLE_GROWTH.';
                }
                return wasmTable.length - 1;
            }
            const setWasmTableEntry = (idx, func) => {
                wasmTable.set(idx, func);
                wasmTableMirror[idx] = wasmTable.get(idx);
            };
            function addFunction(func, sig) {
                assert(typeof func !== 'undefined');
                const rtn = getFunctionAddress(func);
                if (rtn) {
                    return rtn;
                }
                const ret = getEmptyTableSlot();
                try {
                    setWasmTableEntry(ret, func);
                }
                catch (err) {
                    if (!(err instanceof TypeError)) {
                        throw err;
                    }
                    assert(typeof sig !== 'undefined', 'Missing signature argument to addFunction: ' + func);
                    const wrapped = convertJsFunctionToWasm(func, sig);
                    setWasmTableEntry(ret, wrapped);
                }
                functionsInTableMap.set(func, ret);
                return ret;
            }
            const FSNode = function (parent, name, mode, rdev) {
                if (!parent) {
                    parent = this;
                }
                this.parent = parent;
                this.mount = parent.mount;
                this.mounted = null;
                this.id = FS.nextInode++;
                this.name = name;
                this.mode = mode;
                this.node_ops = {};
                this.stream_ops = {};
                this.rdev = rdev;
            };
            const readMode = 292 | 73;
            const writeMode = 146;
            Object.defineProperties(FSNode.prototype, {
                read: {
                    get: function () {
                        return (this.mode & readMode) === readMode;
                    },
                    set: function (val) {
                        val ? (this.mode |= readMode) : (this.mode &= ~readMode);
                    },
                },
                write: {
                    get: function () {
                        return (this.mode & writeMode) === writeMode;
                    },
                    set: function (val) {
                        val ? (this.mode |= writeMode) : (this.mode &= ~writeMode);
                    },
                },
                isFolder: {
                    get: function () {
                        return FS.isDir(this.mode);
                    },
                },
                isDevice: {
                    get: function () {
                        return FS.isChrdev(this.mode);
                    },
                },
            });
            FS.FSNode = FSNode;
            FS.createPreloadedFile = FS_createPreloadedFile;
            FS.staticInit();
            ERRNO_CODES = {
                EPERM: 63,
                ENOENT: 44,
                ESRCH: 71,
                EINTR: 27,
                EIO: 29,
                ENXIO: 60,
                E2BIG: 1,
                ENOEXEC: 45,
                EBADF: 8,
                ECHILD: 12,
                EAGAIN: 6,
                EWOULDBLOCK: 6,
                ENOMEM: 48,
                EACCES: 2,
                EFAULT: 21,
                ENOTBLK: 105,
                EBUSY: 10,
                EEXIST: 20,
                EXDEV: 75,
                ENODEV: 43,
                ENOTDIR: 54,
                EISDIR: 31,
                EINVAL: 28,
                ENFILE: 41,
                EMFILE: 33,
                ENOTTY: 59,
                ETXTBSY: 74,
                EFBIG: 22,
                ENOSPC: 51,
                ESPIPE: 70,
                EROFS: 69,
                EMLINK: 34,
                EPIPE: 64,
                EDOM: 18,
                ERANGE: 68,
                ENOMSG: 49,
                EIDRM: 24,
                ECHRNG: 106,
                EL2NSYNC: 156,
                EL3HLT: 107,
                EL3RST: 108,
                ELNRNG: 109,
                EUNATCH: 110,
                ENOCSI: 111,
                EL2HLT: 112,
                EDEADLK: 16,
                ENOLCK: 46,
                EBADE: 113,
                EBADR: 114,
                EXFULL: 115,
                ENOANO: 104,
                EBADRQC: 103,
                EBADSLT: 102,
                EDEADLOCK: 16,
                EBFONT: 101,
                ENOSTR: 100,
                ENODATA: 116,
                ETIME: 117,
                ENOSR: 118,
                ENONET: 119,
                ENOPKG: 120,
                EREMOTE: 121,
                ENOLINK: 47,
                EADV: 122,
                ESRMNT: 123,
                ECOMM: 124,
                EPROTO: 65,
                EMULTIHOP: 36,
                EDOTDOT: 125,
                EBADMSG: 9,
                ENOTUNIQ: 126,
                EBADFD: 127,
                EREMCHG: 128,
                ELIBACC: 129,
                ELIBBAD: 130,
                ELIBSCN: 131,
                ELIBMAX: 132,
                ELIBEXEC: 133,
                ENOSYS: 52,
                ENOTEMPTY: 55,
                ENAMETOOLONG: 37,
                ELOOP: 32,
                EOPNOTSUPP: 138,
                EPFNOSUPPORT: 139,
                ECONNRESET: 15,
                ENOBUFS: 42,
                EAFNOSUPPORT: 5,
                EPROTOTYPE: 67,
                ENOTSOCK: 57,
                ENOPROTOOPT: 50,
                ESHUTDOWN: 140,
                ECONNREFUSED: 14,
                EADDRINUSE: 3,
                ECONNABORTED: 13,
                ENETUNREACH: 40,
                ENETDOWN: 38,
                ETIMEDOUT: 73,
                EHOSTDOWN: 142,
                EHOSTUNREACH: 23,
                EINPROGRESS: 26,
                EALREADY: 7,
                EDESTADDRREQ: 17,
                EMSGSIZE: 35,
                EPROTONOSUPPORT: 66,
                ESOCKTNOSUPPORT: 137,
                EADDRNOTAVAIL: 4,
                ENETRESET: 39,
                EISCONN: 30,
                ENOTCONN: 53,
                ETOOMANYREFS: 141,
                EUSERS: 136,
                EDQUOT: 19,
                ESTALE: 72,
                ENOTSUP: 138,
                ENOMEDIUM: 148,
                EILSEQ: 25,
                EOVERFLOW: 61,
                ECANCELED: 11,
                ENOTRECOVERABLE: 56,
                EOWNERDEAD: 62,
                ESTRPIPE: 135,
            };
            function checkIncomingModuleAPI() {
                ignoredModuleProp('fetchSettings');
            }
            var wasmImports = {
                __assert_fail: ___assert_fail,
                __cxa_throw: ___cxa_throw,
                __syscall_fcntl64: ___syscall_fcntl64,
                __syscall_openat: ___syscall_openat,
                _emscripten_get_now_is_monotonic: __emscripten_get_now_is_monotonic,
                _gmtime_js: __gmtime_js,
                _localtime_js: __localtime_js,
                _tzset_js: __tzset_js,
                abort: _abort,
                emscripten_date_now: _emscripten_date_now,
                emscripten_get_now: _emscripten_get_now,
                emscripten_memcpy_big: _emscripten_memcpy_big,
                emscripten_resize_heap: _emscripten_resize_heap,
                environ_get: _environ_get,
                environ_sizes_get: _environ_sizes_get,
                fd_close: _fd_close,
                fd_fdstat_get: _fd_fdstat_get,
                fd_read: _fd_read,
                fd_seek: _fd_seek,
                fd_write: _fd_write,
            };
            const asm = createWasm();
            const ___wasm_call_ctors = createExportWrapper('__wasm_call_ctors');
            var _malloc = (Module._malloc = createExportWrapper('malloc'));
            const _free = (Module._free = createExportWrapper('free'));
            var ___errno_location = createExportWrapper('__errno_location');
            const _webav_init = (Module._webav_init = createExportWrapper('webav_init'));
            const _webav_uninit = (Module._webav_uninit = createExportWrapper('webav_uninit'));
            const _webav_set_log_data_callback = (Module._webav_set_log_data_callback = createExportWrapper('webav_set_log_data_callback'));
            const _webav_set_video_data_callback = (Module._webav_set_video_data_callback =
                createExportWrapper('webav_set_video_data_callback'));
            const _webav_set_audio_data_callback = (Module._webav_set_audio_data_callback =
                createExportWrapper('webav_set_audio_data_callback'));
            const _webav_intercom_set_audio_callback = (Module._webav_intercom_set_audio_callback =
                createExportWrapper('webav_intercom_set_audio_callback'));
            const _webav_push_rtp_data = (Module._webav_push_rtp_data =
                createExportWrapper('webav_push_rtp_data'));
            const _webav_push_video_data = (Module._webav_push_video_data =
                createExportWrapper('webav_push_video_data'));
            const _webav_set_decrypt_key = (Module._webav_set_decrypt_key =
                createExportWrapper('webav_set_decrypt_key'));
            const _webav_set_cloud_decrypt_key = (Module._webav_set_cloud_decrypt_key = createExportWrapper('webav_set_cloud_decrypt_key'));
            const _webav_start_split_cloud_data = (Module._webav_start_split_cloud_data =
                createExportWrapper('webav_start_split_cloud_data'));
            const _webav_stop_split_cloud_data = (Module._webav_stop_split_cloud_data = createExportWrapper('webav_stop_split_cloud_data'));
            const _webav_set_cloud_video_callback = (Module._webav_set_cloud_video_callback =
                createExportWrapper('webav_set_cloud_video_callback'));
            const _webav_local_file_start = (Module._webav_local_file_start =
                createExportWrapper('webav_local_file_start'));
            const _webav_local_file_stop = (Module._webav_local_file_stop =
                createExportWrapper('webav_local_file_stop'));
            const _webav_local_file_get_frame = (Module._webav_local_file_get_frame = createExportWrapper('webav_local_file_get_frame'));
            const _webav_local_file_get_duration = (Module._webav_local_file_get_duration =
                createExportWrapper('webav_local_file_get_duration'));
            const _webav_intercom_enable_audio_effect = (Module._webav_intercom_enable_audio_effect =
                createExportWrapper('webav_intercom_enable_audio_effect'));
            const _webav_intercom_set_audio_effect = (Module._webav_intercom_set_audio_effect =
                createExportWrapper('webav_intercom_set_audio_effect'));
            const _webav_intercom_set_encode_params = (Module._webav_intercom_set_encode_params =
                createExportWrapper('webav_intercom_set_encode_params'));
            const _webav_intercom_set_encode_aes_key = (Module._webav_intercom_set_encode_aes_key =
                createExportWrapper('webav_intercom_set_encode_aes_key'));
            const _webav_intercom_set_encode_aes_iv = (Module._webav_intercom_set_encode_aes_iv =
                createExportWrapper('webav_intercom_set_encode_aes_iv'));
            const _webav_intercom_set_rtp_decode_aes_key = (Module._webav_intercom_set_rtp_decode_aes_key =
                createExportWrapper('webav_intercom_set_rtp_decode_aes_key'));
            const _webav_intercom_init = (Module._webav_intercom_init =
                createExportWrapper('webav_intercom_init'));
            const _webav_intercom_release = (Module._webav_intercom_release =
                createExportWrapper('webav_intercom_release'));
            const _webav_intercom_encode = (Module._webav_intercom_encode =
                createExportWrapper('webav_intercom_encode'));
            const _webav_intercom_rtp_decode = (Module._webav_intercom_rtp_decode = createExportWrapper('webav_intercom_rtp_decode'));
            const _webav_set_degree = (Module._webav_set_degree = createExportWrapper('webav_set_degree'));
            const _webav_intercom_enable_aec = (Module._webav_intercom_enable_aec = createExportWrapper('webav_intercom_enable_aec'));
            const setTempRet0 = createExportWrapper('setTempRet0');
            var _fflush = (Module._fflush = createExportWrapper('fflush'));
            const _setThrew = createExportWrapper('setThrew');
            var _emscripten_stack_init = () => (_emscripten_stack_init = wasmExports.emscripten_stack_init)();
            var _emscripten_stack_get_free = () => (_emscripten_stack_get_free = wasmExports.emscripten_stack_get_free)();
            var _emscripten_stack_get_base = () => (_emscripten_stack_get_base = wasmExports.emscripten_stack_get_base)();
            var _emscripten_stack_get_end = () => (_emscripten_stack_get_end = wasmExports.emscripten_stack_get_end)();
            var stackSave = createExportWrapper('stackSave');
            var stackRestore = createExportWrapper('stackRestore');
            var stackAlloc = createExportWrapper('stackAlloc');
            var _emscripten_stack_get_current = () => (_emscripten_stack_get_current = wasmExports.emscripten_stack_get_current)();
            var ___cxa_is_pointer_type = createExportWrapper('__cxa_is_pointer_type');
            const dynCall_iiiij = (Module.dynCall_iiiij = createExportWrapper('dynCall_iiiij'));
            const dynCall_viiiji = (Module.dynCall_viiiji = createExportWrapper('dynCall_viiiji'));
            const dynCall_jiji = (Module.dynCall_jiji = createExportWrapper('dynCall_jiji'));
            const _ff_h264_cabac_tables = (Module._ff_h264_cabac_tables = 127460);
            Module.ccall = ccall;
            Module.addFunction = addFunction;
            const missingLibrarySymbols = [
                'writeI53ToI64',
                'writeI53ToI64Clamped',
                'writeI53ToI64Signaling',
                'writeI53ToU64Clamped',
                'writeI53ToU64Signaling',
                'readI53FromI64',
                'readI53FromU64',
                'convertI32PairToI53',
                'convertU32PairToI53',
                'exitJS',
                'arraySum',
                'addDays',
                'inetPton4',
                'inetNtop4',
                'inetPton6',
                'inetNtop6',
                'readSockaddr',
                'writeSockaddr',
                'getHostByName',
                'getCallstack',
                'emscriptenLog',
                'convertPCtoSourceLocation',
                'readEmAsmArgs',
                'jstoi_q',
                'jstoi_s',
                'listenOnce',
                'autoResumeAudioContext',
                'dynCallLegacy',
                'getDynCaller',
                'dynCall',
                'handleException',
                'runtimeKeepalivePush',
                'runtimeKeepalivePop',
                'callUserCallback',
                'maybeExit',
                'safeSetTimeout',
                'asmjsMangle',
                'handleAllocatorInit',
                'HandleAllocator',
                'getNativeTypeSize',
                'STACK_SIZE',
                'STACK_ALIGN',
                'POINTER_SIZE',
                'ASSERTIONS',
                'cwrap',
                'removeFunction',
                'reallyNegative',
                'unSign',
                'strLen',
                'reSign',
                'formatString',
                'intArrayToString',
                'AsciiToString',
                'UTF16ToString',
                'stringToUTF16',
                'lengthBytesUTF16',
                'UTF32ToString',
                'stringToUTF32',
                'lengthBytesUTF32',
                'registerKeyEventCallback',
                'maybeCStringToJsString',
                'findEventTarget',
                'findCanvasEventTarget',
                'getBoundingClientRect',
                'fillMouseEventData',
                'registerMouseEventCallback',
                'registerWheelEventCallback',
                'registerUiEventCallback',
                'registerFocusEventCallback',
                'fillDeviceOrientationEventData',
                'registerDeviceOrientationEventCallback',
                'fillDeviceMotionEventData',
                'registerDeviceMotionEventCallback',
                'screenOrientation',
                'fillOrientationChangeEventData',
                'registerOrientationChangeEventCallback',
                'fillFullscreenChangeEventData',
                'registerFullscreenChangeEventCallback',
                'JSEvents_requestFullscreen',
                'JSEvents_resizeCanvasForFullscreen',
                'registerRestoreOldStyle',
                'hideEverythingExceptGivenElement',
                'restoreHiddenElements',
                'setLetterbox',
                'softFullscreenResizeWebGLRenderTarget',
                'doRequestFullscreen',
                'fillPointerlockChangeEventData',
                'registerPointerlockChangeEventCallback',
                'registerPointerlockErrorEventCallback',
                'requestPointerLock',
                'fillVisibilityChangeEventData',
                'registerVisibilityChangeEventCallback',
                'registerTouchEventCallback',
                'fillGamepadEventData',
                'registerGamepadEventCallback',
                'registerBeforeUnloadEventCallback',
                'fillBatteryEventData',
                'battery',
                'registerBatteryEventCallback',
                'setCanvasElementSize',
                'getCanvasElementSize',
                'jsStackTrace',
                'stackTrace',
                'checkWasiClock',
                'wasiRightsToMuslOFlags',
                'wasiOFlagsToMuslOFlags',
                'createDyncallWrapper',
                'setImmediateWrapped',
                'clearImmediateWrapped',
                'polyfillSetImmediate',
                'getPromise',
                'makePromise',
                'idsToPromises',
                'makePromiseCallback',
                'findMatchingCatch',
                'setMainLoop',
                'getSocketFromFD',
                'getSocketAddress',
                '_setNetworkCallback',
                'heapObjectForWebGLType',
                'heapAccessShiftForWebGLHeap',
                'webgl_enable_ANGLE_instanced_arrays',
                'webgl_enable_OES_vertex_array_object',
                'webgl_enable_WEBGL_draw_buffers',
                'webgl_enable_WEBGL_multi_draw',
                'emscriptenWebGLGet',
                'computeUnpackAlignedImageSize',
                'colorChannelsInGlTextureFormat',
                'emscriptenWebGLGetTexPixelData',
                '__glGenObject',
                'emscriptenWebGLGetUniform',
                'webglGetUniformLocation',
                'webglPrepareUniformLocationsBeforeFirstUse',
                'webglGetLeftBracePos',
                'emscriptenWebGLGetVertexAttrib',
                '__glGetActiveAttribOrUniform',
                'writeGLArray',
                'registerWebGlEventCallback',
                'runAndAbortIfError',
                'SDL_unicode',
                'SDL_ttfContext',
                'SDL_audio',
                'GLFW_Window',
                'ALLOC_NORMAL',
                'ALLOC_STACK',
                'allocate',
                'writeStringToMemory',
                'writeAsciiToMemory',
            ];
            missingLibrarySymbols.forEach(missingLibrarySymbol);
            const unexportedSymbols = [
                'run',
                'addOnPreRun',
                'addOnInit',
                'addOnPreMain',
                'addOnExit',
                'addOnPostRun',
                'addRunDependency',
                'removeRunDependency',
                'FS_createFolder',
                'FS_createPath',
                'FS_createDataFile',
                'FS_createLazyFile',
                'FS_createLink',
                'FS_createDevice',
                'FS_unlink',
                'out',
                'err',
                'callMain',
                'abort',
                'keepRuntimeAlive',
                'wasmMemory',
                'wasmTable',
                'wasmExports',
                'stackAlloc',
                'stackSave',
                'stackRestore',
                'getTempRet0',
                'setTempRet0',
                'writeStackCookie',
                'checkStackCookie',
                'convertI32PairToI53Checked',
                'ptrToString',
                'zeroMemory',
                'getHeapMax',
                'growMemory',
                'ENV',
                'MONTH_DAYS_REGULAR',
                'MONTH_DAYS_LEAP',
                'MONTH_DAYS_REGULAR_CUMULATIVE',
                'MONTH_DAYS_LEAP_CUMULATIVE',
                'isLeapYear',
                'ydayFromDate',
                'ERRNO_CODES',
                'ERRNO_MESSAGES',
                'setErrNo',
                'DNS',
                'Protocols',
                'Sockets',
                'initRandomFill',
                'randomFill',
                'timers',
                'warnOnce',
                'UNWIND_CACHE',
                'readEmAsmArgsArray',
                'getExecutableName',
                'asyncLoad',
                'alignMemory',
                'mmapAlloc',
                'getCFunc',
                'uleb128Encode',
                'sigToWasmTypes',
                'generateFuncType',
                'convertJsFunctionToWasm',
                'freeTableIndexes',
                'functionsInTableMap',
                'getEmptyTableSlot',
                'updateTableMap',
                'getFunctionAddress',
                'setValue',
                'getValue',
                'PATH',
                'PATH_FS',
                'UTF8Decoder',
                'UTF8ArrayToString',
                'UTF8ToString',
                'stringToUTF8Array',
                'stringToUTF8',
                'lengthBytesUTF8',
                'intArrayFromString',
                'stringToAscii',
                'UTF16Decoder',
                'stringToNewUTF8',
                'stringToUTF8OnStack',
                'writeArrayToMemory',
                'JSEvents',
                'specialHTMLTargets',
                'currentFullscreenStrategy',
                'restoreOldWindowedStyle',
                'demangle',
                'demangleAll',
                'ExitStatus',
                'getEnvStrings',
                'doReadv',
                'doWritev',
                'promiseMap',
                'uncaughtExceptionCount',
                'exceptionLast',
                'exceptionCaught',
                'ExceptionInfo',
                'Browser',
                'wget',
                'SYSCALLS',
                'preloadPlugins',
                'FS_createPreloadedFile',
                'FS_modeStringToFlags',
                'FS_getMode',
                'FS_stdin_getChar_buffer',
                'FS_stdin_getChar',
                'FS',
                'MEMFS',
                'TTY',
                'PIPEFS',
                'SOCKFS',
                'tempFixedLengthArray',
                'miniTempWebGLFloatBuffers',
                'miniTempWebGLIntBuffers',
                'GL',
                'emscripten_webgl_power_preferences',
                'AL',
                'GLUT',
                'EGL',
                'GLEW',
                'IDBStore',
                'SDL',
                'SDL_gfx',
                'GLFW',
                'allocateUTF8',
                'allocateUTF8OnStack',
            ];
            unexportedSymbols.forEach(unexportedRuntimeSymbol);
            let calledRun;
            dependenciesFulfilled = function runCaller() {
                if (!calledRun)
                    run();
                if (!calledRun)
                    dependenciesFulfilled = runCaller;
            };
            function stackCheckInit() {
                _emscripten_stack_init();
                writeStackCookie();
            }
            function run() {
                if (runDependencies > 0) {
                    return;
                }
                stackCheckInit();
                preRun();
                if (runDependencies > 0) {
                    return;
                }
                function doRun() {
                    if (calledRun)
                        return;
                    calledRun = true;
                    Module.calledRun = true;
                    if (ABORT)
                        return;
                    initRuntime();
                    readyPromiseResolve(Module);
                    if (Module.onRuntimeInitialized)
                        Module.onRuntimeInitialized();
                    assert(!Module._main, 'compiled without a main, but one is present. if you added it from JS, use Module["onRuntimeInitialized"]');
                    postRun();
                }
                if (Module.setStatus) {
                    Module.setStatus('Running...');
                    setTimeout(function () {
                        setTimeout(function () {
                            Module.setStatus('');
                        }, 1);
                        doRun();
                    }, 1);
                }
                else {
                    doRun();
                }
                checkStackCookie();
            }
            if (Module.preInit) {
                if (typeof Module.preInit === 'function')
                    Module.preInit = [Module.preInit];
                while (Module.preInit.length > 0) {
                    Module.preInit.pop()();
                }
            }
            run();
            return moduleArg.ready;
        });
    };
})();
exports.default = Module;

};
__mods["events"]=function(module,exports,require){
class EventEmitter{constructor(){this._e={};}
on(n,f){(this._e[n]=this._e[n]||[]).push(f);return this;}
addListener(n,f){return this.on(n,f);}
once(n,f){const g=(...a)=>{this.removeListener(n,g);f(...a);};return this.on(n,g);}
removeListener(n,f){const a=this._e[n];if(a)this._e[n]=a.filter(x=>x!==f);return this;}
removeAllListeners(n){if(n)delete this._e[n];else this._e={};return this;}
emit(n,...a){const l=this._e[n];if(!l||!l.length)return false;[...l].forEach(f=>f(...a));return true;}
listeners(n){return [...(this._e[n]||[])];}}
exports.EventEmitter=EventEmitter;exports.default=EventEmitter;
};
var __r=(function(){var m={exports:{}};__cache.record=m;__mods.record(m,m.exports,__req(__maps.record));return m.exports;})();window.RecordVideo=__r.default||__r;
})();