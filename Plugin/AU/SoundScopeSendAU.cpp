#include "SoundScopeIPC.h"

#include <AudioToolbox/AudioToolbox.h>
#include <CoreFoundation/CoreFoundation.h>
#include <algorithm>
#include <cmath>
#include <cstring>
#include <vector>

namespace {

constexpr AudioUnitParameterID kParamSendChannel = 0;
struct PropListener {
    AudioUnitPropertyID propID;
    AudioUnitPropertyListenerProc proc;
    void *userData;
};


struct SoundScopeSendAU {
    AudioComponentPlugInInterface interface;
    AudioComponentInstance componentInstance = nullptr;

    bool initialized = false;
    UInt32 maxFramesPerSlice = 4096;
    UInt32 bypass = 0;
    UInt32 inPlace = 1;
    Float32 sendChannel = 1.0f; // 1..8

    AudioStreamBasicDescription inputFormat{};
    AudioStreamBasicDescription outputFormat{};

    AURenderCallbackStruct inputCallback{};
    bool hasInputCallback = false;
    AudioUnitConnection inputConnection{};
    bool hasInputConnection = false;

    std::vector<float> scratchL;
    std::vector<float> scratchR;

    std::vector<PropListener> propListeners;
    AUPreset currentPreset{ -1, CFSTR("Default") };
    SoundScopeSharedMemory *shm = nullptr;

    SoundScopeSendAU() {
        setDefaultFormat(inputFormat, 2, 48000.0);
        setDefaultFormat(outputFormat, 2, 48000.0);
        shm = soundscope_ipc_open();
    }

    ~SoundScopeSendAU() {
        if (currentPreset.presetName) {
            CFRelease(currentPreset.presetName);
            currentPreset.presetName = nullptr;
        }
        soundscope_ipc_close(shm);
        shm = nullptr;
    }

    void setPreset(SInt32 num, CFStringRef name) {
        if (currentPreset.presetName) CFRelease(currentPreset.presetName);
        currentPreset.presetNumber = num;
        currentPreset.presetName = static_cast<CFStringRef>(CFRetain(name ? name : CFSTR("Default")));
    }

    void notifyPropertyChanged(AudioUnitPropertyID inID, AudioUnitScope inScope, AudioUnitElement inElement) {
        auto copy = propListeners;
        for (const auto &l : copy) {
            if (l.propID == inID && l.proc) {
                l.proc(l.userData, componentInstance, inID, inScope, inElement);
            }
        }
    }

    static void setDefaultFormat(AudioStreamBasicDescription &asbd, UInt32 channels, Float64 sr) {
        std::memset(&asbd, 0, sizeof(asbd));
        asbd.mSampleRate = sr;
        asbd.mFormatID = kAudioFormatLinearPCM;
        asbd.mFormatFlags = static_cast<UInt32>(kAudioFormatFlagsNativeFloatPacked) | static_cast<UInt32>(kAudioFormatFlagIsNonInterleaved);
        asbd.mBytesPerPacket = sizeof(Float32);
        asbd.mFramesPerPacket = 1;
        asbd.mBytesPerFrame = sizeof(Float32);
        asbd.mChannelsPerFrame = channels;
        asbd.mBitsPerChannel = 32;
    }

    static bool isValidStreamFormat(const AudioStreamBasicDescription &asbd) {
        if (asbd.mFormatID != kAudioFormatLinearPCM) return false;
        if (asbd.mSampleRate <= 0.0) return false;
        if (asbd.mChannelsPerFrame != 1 && asbd.mChannelsPerFrame != 2) return false;
        if ((asbd.mFormatFlags & kAudioFormatFlagIsFloat) == 0) return false;
        if ((asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) == 0) return false;
        if (asbd.mBitsPerChannel != 32) return false;
        return true;
    }
};

// MARK: - AUv2 Core Operations

OSStatus auInitialize(void *self) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    if (au->inputFormat.mChannelsPerFrame != au->outputFormat.mChannelsPerFrame) {
        return kAudioUnitErr_FormatNotSupported;
    }
    au->scratchL.assign(au->maxFramesPerSlice, 0.0f);
    au->scratchR.assign(au->maxFramesPerSlice, 0.0f);
    if (!au->shm) {
        au->shm = soundscope_ipc_open();
    }
    au->initialized = true;
    return noErr;
}

OSStatus auUninitialize(void *self) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    au->initialized = false;
    return noErr;
}

OSStatus auReset(void *self, AudioUnitScope, AudioUnitElement) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    std::fill(au->scratchL.begin(), au->scratchL.end(), 0.0f);
    std::fill(au->scratchR.begin(), au->scratchR.end(), 0.0f);
    return noErr;
}

OSStatus auGetPropertyInfo(
    void *self,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    UInt32 *outDataSize,
    Boolean *outWritable
) {
    (void)self;
    UInt32 size = 0;
    Boolean writable = false;

    switch (inID) {
    case kAudioUnitProperty_ElementCount:
        if (inScope != kAudioUnitScope_Global && inScope != kAudioUnitScope_Input && inScope != kAudioUnitScope_Output) {
            return kAudioUnitErr_InvalidScope;
        }
        size = sizeof(UInt32);
        writable = false;
        break;

    case kAudioUnitProperty_StreamFormat:
        if (inScope != kAudioUnitScope_Input && inScope != kAudioUnitScope_Output) {
            return kAudioUnitErr_InvalidScope;
        }
        if (inElement != 0) return kAudioUnitErr_InvalidElement;
        size = sizeof(AudioStreamBasicDescription);
        writable = true;
        break;

    case kAudioUnitProperty_SupportedNumChannels:
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        size = sizeof(AUChannelInfo) * 2;
        writable = false;
        break;

    case kAudioUnitProperty_MaximumFramesPerSlice:
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        size = sizeof(UInt32);
        writable = true;
        break;

    case kAudioUnitProperty_SetRenderCallback:
        if (inScope != kAudioUnitScope_Input && inScope != kAudioUnitScope_Global) {
            return kAudioUnitErr_InvalidScope;
        }
        if (inElement != 0) return kAudioUnitErr_InvalidElement;
        size = sizeof(AURenderCallbackStruct);
        writable = true;
        break;

    case kAudioUnitProperty_MakeConnection:
        if (inScope != kAudioUnitScope_Input) return kAudioUnitErr_InvalidScope;
        if (inElement != 0) return kAudioUnitErr_InvalidElement;
        size = sizeof(AudioUnitConnection);
        writable = true;
        break;

    case kAudioUnitProperty_ParameterList:
        if (inScope == kAudioUnitScope_Global && inElement == 0) {
            size = sizeof(AudioUnitParameterID);
        } else {
            size = 0;
        }
        writable = false;
        break;

    case kAudioUnitProperty_ParameterInfo:
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (inElement != kParamSendChannel) return kAudioUnitErr_InvalidParameter;
        size = sizeof(AudioUnitParameterInfo);
        writable = false;
        break;

    case kAudioUnitProperty_Latency:
    case kAudioUnitProperty_TailTime:
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        size = sizeof(Float64);
        writable = false;
        break;

    case kAudioUnitProperty_BypassEffect:
    case kAudioUnitProperty_InPlaceProcessing:
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        size = sizeof(UInt32);
        writable = true;
        break;

    case kAudioUnitProperty_ClassInfo:
    case kAudioUnitProperty_ClassInfoFromDocument:
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        size = sizeof(CFPropertyListRef);
        writable = true;
        break;
    case kAudioUnitProperty_PresentPreset:
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        size = sizeof(AUPreset);
        writable = true;
        break;


    default:
        return kAudioUnitErr_InvalidProperty;
    }

    if (outDataSize) *outDataSize = size;
    if (outWritable) *outWritable = writable;
    return noErr;
}

OSStatus auGetProperty(
    void *self,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    void *outData,
    UInt32 *ioDataSize
) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    if (!outData || !ioDataSize) return kAudio_ParamError;

    switch (inID) {
    case kAudioUnitProperty_ElementCount: {
        if (*ioDataSize < sizeof(UInt32)) return kAudio_ParamError;
        *static_cast<UInt32 *>(outData) = 1;
        *ioDataSize = sizeof(UInt32);
        return noErr;
    }

    case kAudioUnitProperty_StreamFormat: {
        if (inElement != 0) return kAudioUnitErr_InvalidElement;
        if (*ioDataSize < sizeof(AudioStreamBasicDescription)) return kAudio_ParamError;
        if (inScope == kAudioUnitScope_Input) {
            *static_cast<AudioStreamBasicDescription *>(outData) = au->inputFormat;
        } else if (inScope == kAudioUnitScope_Output) {
            *static_cast<AudioStreamBasicDescription *>(outData) = au->outputFormat;
        } else {
            return kAudioUnitErr_InvalidScope;
        }
        *ioDataSize = sizeof(AudioStreamBasicDescription);
        return noErr;
    }

    case kAudioUnitProperty_SupportedNumChannels: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (*ioDataSize < sizeof(AUChannelInfo) * 2) return kAudio_ParamError;
        auto *info = static_cast<AUChannelInfo *>(outData);
        info[0] = {1, 1};
        info[1] = {2, 2};
        *ioDataSize = sizeof(AUChannelInfo) * 2;
        return noErr;
    }

    case kAudioUnitProperty_MaximumFramesPerSlice: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (*ioDataSize < sizeof(UInt32)) return kAudio_ParamError;
        *static_cast<UInt32 *>(outData) = au->maxFramesPerSlice;
        *ioDataSize = sizeof(UInt32);
        return noErr;
    }

    case kAudioUnitProperty_ParameterList: {
        if (inScope == kAudioUnitScope_Global && inElement == 0) {
            if (*ioDataSize < sizeof(AudioUnitParameterID)) return kAudio_ParamError;
            *static_cast<AudioUnitParameterID *>(outData) = kParamSendChannel;
            *ioDataSize = sizeof(AudioUnitParameterID);
        } else {
            *ioDataSize = 0;
        }
        return noErr;
    }

    case kAudioUnitProperty_ParameterInfo: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (inElement != kParamSendChannel) return kAudioUnitErr_InvalidParameter;
        if (*ioDataSize < sizeof(AudioUnitParameterInfo)) return kAudio_ParamError;
        AudioUnitParameterInfo info{};
        std::strncpy(info.name, "Send Channel", sizeof(info.name) - 1);
        info.cfNameString = CFSTR("Send Channel");
        info.unit = kAudioUnitParameterUnit_Indexed;
        info.minValue = 1.0f;
        info.maxValue = static_cast<AudioUnitParameterValue>(SOUNDSCOPE_MAX_CHANNELS);
        info.defaultValue = 1.0f;
        info.flags = kAudioUnitParameterFlag_IsWritable
                   | kAudioUnitParameterFlag_IsReadable
                   | kAudioUnitParameterFlag_HasCFNameString;
        *static_cast<AudioUnitParameterInfo *>(outData) = info;
        *ioDataSize = sizeof(AudioUnitParameterInfo);
        return noErr;
    }

    case kAudioUnitProperty_Latency:
    case kAudioUnitProperty_TailTime: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (*ioDataSize < sizeof(Float64)) return kAudio_ParamError;
        *static_cast<Float64 *>(outData) = 0.0;
        *ioDataSize = sizeof(Float64);
        return noErr;
    }

    case kAudioUnitProperty_BypassEffect: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (*ioDataSize < sizeof(UInt32)) return kAudio_ParamError;
        *static_cast<UInt32 *>(outData) = au->bypass;
        *ioDataSize = sizeof(UInt32);
        return noErr;
    }

    case kAudioUnitProperty_InPlaceProcessing: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (*ioDataSize < sizeof(UInt32)) return kAudio_ParamError;
        *static_cast<UInt32 *>(outData) = au->inPlace;
        *ioDataSize = sizeof(UInt32);
        return noErr;
    }

    case kAudioUnitProperty_ClassInfo:
    case kAudioUnitProperty_ClassInfoFromDocument: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (*ioDataSize < sizeof(CFPropertyListRef)) return kAudio_ParamError;
        CFMutableDictionaryRef dict = CFDictionaryCreateMutable(
            kCFAllocatorDefault, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks
        );
        SInt32 version = 0;
        SInt32 type = kAudioUnitType_Effect;
        SInt32 subtype = 'SScp';
        SInt32 manuf = 'TMcn';
        CFNumberRef nVer = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &version);
        CFNumberRef nType = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &type);
        CFNumberRef nSub = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &subtype);
        CFNumberRef nMan = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &manuf);
        Float32 ch = au->sendChannel;
        CFNumberRef nCh = CFNumberCreate(kCFAllocatorDefault, kCFNumberFloat32Type, &ch);

        CFDictionarySetValue(dict, CFSTR(kAUPresetVersionKey), nVer);
        CFDictionarySetValue(dict, CFSTR(kAUPresetTypeKey), nType);
        CFDictionarySetValue(dict, CFSTR(kAUPresetSubtypeKey), nSub);
        CFDictionarySetValue(dict, CFSTR(kAUPresetManufacturerKey), nMan);
        CFDictionarySetValue(dict, CFSTR(kAUPresetNameKey), au->currentPreset.presetName ? au->currentPreset.presetName : CFSTR("Default"));
        CFDictionarySetValue(dict, CFSTR("sendChannel"), nCh);

        CFRelease(nVer);
        CFRelease(nType);
        CFRelease(nSub);
        CFRelease(nMan);
        CFRelease(nCh);

        *static_cast<CFPropertyListRef *>(outData) = dict;
        *ioDataSize = sizeof(CFPropertyListRef);
        return noErr;
    }

    case kAudioUnitProperty_PresentPreset: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (*ioDataSize < sizeof(AUPreset)) return kAudio_ParamError;
        AUPreset preset = au->currentPreset;
        if (preset.presetName) CFRetain(preset.presetName);
        *static_cast<AUPreset *>(outData) = preset;
        *ioDataSize = sizeof(AUPreset);
        return noErr;
    }

    default:
        return kAudioUnitErr_InvalidProperty;
    }
}

OSStatus auSetProperty(
    void *self,
    AudioUnitPropertyID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    const void *inData,
    UInt32 inDataSize
) {
    auto *au = static_cast<SoundScopeSendAU *>(self);

    switch (inID) {
    case kAudioUnitProperty_StreamFormat: {
        if (au->initialized) return kAudioUnitErr_Initialized;
        if (inElement != 0) return kAudioUnitErr_InvalidElement;
        if (!inData || inDataSize < sizeof(AudioStreamBasicDescription)) return kAudio_ParamError;
        const auto &asbd = *static_cast<const AudioStreamBasicDescription *>(inData);
        if (!SoundScopeSendAU::isValidStreamFormat(asbd)) return kAudioUnitErr_FormatNotSupported;
        if (inScope == kAudioUnitScope_Input) {
            au->inputFormat = asbd;
            au->outputFormat.mSampleRate = asbd.mSampleRate;
        } else if (inScope == kAudioUnitScope_Output) {
            au->outputFormat = asbd;
            au->inputFormat.mSampleRate = asbd.mSampleRate;
        } else {
            return kAudioUnitErr_InvalidScope;
        }
        au->notifyPropertyChanged(inID, inScope, inElement);
        return noErr;
    }

    case kAudioUnitProperty_MaximumFramesPerSlice: {
        if (au->initialized) return kAudioUnitErr_Initialized;
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (!inData || inDataSize < sizeof(UInt32)) return kAudio_ParamError;
        UInt32 maxF = *static_cast<const UInt32 *>(inData);
        if (maxF == 0) return kAudio_ParamError;
        au->maxFramesPerSlice = maxF;
        au->notifyPropertyChanged(inID, inScope, inElement);
        return noErr;
    }

    case kAudioUnitProperty_SetRenderCallback: {
        if (inElement != 0) return kAudioUnitErr_InvalidElement;
        if (!inData || inDataSize < sizeof(AURenderCallbackStruct)) return kAudio_ParamError;
        au->inputCallback = *static_cast<const AURenderCallbackStruct *>(inData);
        au->hasInputCallback = (au->inputCallback.inputProc != nullptr);
        if (au->hasInputCallback) au->hasInputConnection = false;
        return noErr;
    }

    case kAudioUnitProperty_MakeConnection: {
        if (inScope != kAudioUnitScope_Input) return kAudioUnitErr_InvalidScope;
        if (inElement != 0) return kAudioUnitErr_InvalidElement;
        if (!inData || inDataSize < sizeof(AudioUnitConnection)) return kAudio_ParamError;
        au->inputConnection = *static_cast<const AudioUnitConnection *>(inData);
        au->hasInputConnection = (au->inputConnection.sourceAudioUnit != nullptr);
        if (au->hasInputConnection) au->hasInputCallback = false;
        return noErr;
    }

    case kAudioUnitProperty_BypassEffect: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (!inData || inDataSize < sizeof(UInt32)) return kAudio_ParamError;
        au->bypass = (*static_cast<const UInt32 *>(inData) != 0) ? 1 : 0;
        au->notifyPropertyChanged(inID, inScope, inElement);
        return noErr;
    }

    case kAudioUnitProperty_InPlaceProcessing: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (!inData || inDataSize < sizeof(UInt32)) return kAudio_ParamError;
        au->inPlace = (*static_cast<const UInt32 *>(inData) != 0) ? 1 : 0;
        return noErr;
    }

    case kAudioUnitProperty_ClassInfo:
    case kAudioUnitProperty_ClassInfoFromDocument: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (!inData || inDataSize < sizeof(CFPropertyListRef)) return kAudio_ParamError;
        CFPropertyListRef plist = *static_cast<const CFPropertyListRef *>(inData);
        if (!plist || CFGetTypeID(plist) != CFDictionaryGetTypeID()) return kAudioUnitErr_InvalidPropertyValue;
        auto dict = static_cast<CFDictionaryRef>(plist);
        CFTypeRef val = CFDictionaryGetValue(dict, CFSTR("sendChannel"));
        if (val && CFGetTypeID(val) == CFNumberGetTypeID()) {
            Float32 ch = 1.0f;
            if (CFNumberGetValue(static_cast<CFNumberRef>(val), kCFNumberFloat32Type, &ch)) {
                au->sendChannel = std::clamp(std::round(ch), 1.0f, static_cast<Float32>(SOUNDSCOPE_MAX_CHANNELS));
            }
        }
        CFTypeRef nameVal = CFDictionaryGetValue(dict, CFSTR(kAUPresetNameKey));
        if (nameVal && CFGetTypeID(nameVal) == CFStringGetTypeID()) {
            au->setPreset(au->currentPreset.presetNumber, static_cast<CFStringRef>(nameVal));
        }
        au->notifyPropertyChanged(kAudioUnitProperty_PresentPreset, kAudioUnitScope_Global, 0);
        return noErr;
    }

    case kAudioUnitProperty_PresentPreset: {
        if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
        if (!inData || inDataSize < sizeof(AUPreset)) return kAudio_ParamError;
        const auto &preset = *static_cast<const AUPreset *>(inData);
        au->setPreset(preset.presetNumber, preset.presetName);
        au->notifyPropertyChanged(inID, inScope, inElement);
        return noErr;
    }

    default:
        return kAudioUnitErr_InvalidProperty;
    }
}

OSStatus auGetParameter(
    void *self,
    AudioUnitParameterID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    AudioUnitParameterValue *outValue
) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    if (!outValue) return kAudio_ParamError;
    if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
    if (inElement != 0) return kAudioUnitErr_InvalidElement;
    if (inID != kParamSendChannel) return kAudioUnitErr_InvalidParameter;
    *outValue = au->sendChannel;
    return noErr;
}

OSStatus auSetParameter(
    void *self,
    AudioUnitParameterID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    AudioUnitParameterValue inValue,
    UInt32
) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    if (inScope != kAudioUnitScope_Global) return kAudioUnitErr_InvalidScope;
    if (inElement != 0) return kAudioUnitErr_InvalidElement;
    if (inID != kParamSendChannel) return kAudioUnitErr_InvalidParameter;
    au->sendChannel = std::clamp(std::round(inValue), 1.0f, static_cast<Float32>(SOUNDSCOPE_MAX_CHANNELS));
    return noErr;
}

OSStatus auScheduleParameters(void *self, const AudioUnitParameterEvent *inParameterEvent, UInt32 inNumParamEvents) {
    for (UInt32 i = 0; i < inNumParamEvents; ++i) {
        if (inParameterEvent[i].eventType == kParameterEvent_Immediate) {
            auSetParameter(
                self,
                inParameterEvent[i].parameter,
                inParameterEvent[i].scope,
                inParameterEvent[i].element,
                inParameterEvent[i].eventValues.immediate.value,
                inParameterEvent[i].eventValues.immediate.bufferOffset
            );
        }
    }
    return noErr;
}

OSStatus auAddPropertyListener(void *self, AudioUnitPropertyID inID, AudioUnitPropertyListenerProc inProc, void *inUserData) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    if (!inProc) return kAudio_ParamError;
    au->propListeners.push_back({inID, inProc, inUserData});
    return noErr;
}
OSStatus auRemovePropertyListener(void *self, AudioUnitPropertyID inID, AudioUnitPropertyListenerProc inProc) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    au->propListeners.erase(
        std::remove_if(au->propListeners.begin(), au->propListeners.end(),
            [inID, inProc](const PropListener &l) { return l.propID == inID && l.proc == inProc; }),
        au->propListeners.end()
    );
    return noErr;
}
OSStatus auRemovePropertyListenerWithUserData(void *self, AudioUnitPropertyID inID, AudioUnitPropertyListenerProc inProc, void *inUserData) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    au->propListeners.erase(
        std::remove_if(au->propListeners.begin(), au->propListeners.end(),
            [inID, inProc, inUserData](const PropListener &l) {
                return l.propID == inID && l.proc == inProc && l.userData == inUserData;
            }),
        au->propListeners.end()
    );
    return noErr;
}
OSStatus auAddRenderNotify(void *, AURenderCallback, void *) { return noErr; }
OSStatus auRemoveRenderNotify(void *, AURenderCallback, void *) { return noErr; }

OSStatus auRender(
    void *self,
    AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp,
    UInt32 inOutputBusNumber,
    UInt32 inNumberFrames,
    AudioBufferList *ioData
) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    if (!au->initialized) return kAudioUnitErr_Uninitialized;
    if (inOutputBusNumber != 0) return kAudioUnitErr_InvalidElement;
    if (inNumberFrames > au->maxFramesPerSlice) return kAudioUnitErr_TooManyFramesToProcess;
    if (!ioData || ioData->mNumberBuffers == 0) return kAudio_ParamError;

    const UInt32 byteSize = inNumberFrames * sizeof(Float32);

    // Populate internal buffers when host provides NULL mData pointers (tested by auval)
    if (ioData->mBuffers[0].mData == nullptr) {
        ioData->mBuffers[0].mData = au->scratchL.data();
    }
    ioData->mBuffers[0].mDataByteSize = byteSize;
    if (ioData->mNumberBuffers >= 2) {
        if (ioData->mBuffers[1].mData == nullptr) {
            ioData->mBuffers[1].mData = au->scratchR.data();
        }
        ioData->mBuffers[1].mDataByteSize = byteSize;
    }

    // Pull audio from upstream DAW track/bus
    OSStatus err = noErr;
    if (au->hasInputCallback) {
        err = au->inputCallback.inputProc(
            au->inputCallback.inputProcRefCon,
            ioActionFlags,
            inTimeStamp,
            0,
            inNumberFrames,
            ioData
        );
    } else if (au->hasInputConnection) {
        err = AudioUnitRender(
            au->inputConnection.sourceAudioUnit,
            ioActionFlags,
            inTimeStamp,
            au->inputConnection.sourceOutputNumber,
            inNumberFrames,
            ioData
        );
    } else {
        for (UInt32 b = 0; b < ioData->mNumberBuffers; ++b) {
            if (ioData->mBuffers[b].mData) {
                std::memset(ioData->mBuffers[b].mData, 0, byteSize);
            }
        }
        if (ioActionFlags) *ioActionFlags |= kAudioUnitRenderAction_OutputIsSilence;
    }

    if (err != noErr) return err;

    // Tap audio to shared memory ring buffer (zero latency, lock-free)
    if (!au->bypass && au->shm && inNumberFrames > 0) {
        const auto *left = static_cast<const float *>(ioData->mBuffers[0].mData);
        const auto *right = (ioData->mNumberBuffers >= 2)
            ? static_cast<const float *>(ioData->mBuffers[1].mData)
            : left;
        int slotIdx = std::clamp(static_cast<int>(std::round(au->sendChannel)) - 1, 0, SOUNDSCOPE_MAX_CHANNELS - 1);
        UInt32 sr = static_cast<UInt32>(std::round(au->outputFormat.mSampleRate));
        if (sr == 0) sr = 48000;
        soundscope_ipc_slot_push(&au->shm->slots[slotIdx], left, right, inNumberFrames, sr);
    }

    return noErr;
}

// MARK: - AudioComponentPlugInInterface Boilerplate

OSStatus auOpen(void *self, AudioComponentInstance instance) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    au->componentInstance = instance;
    return noErr;
}

OSStatus auClose(void *self) {
    auto *au = static_cast<SoundScopeSendAU *>(self);
    delete au;
    return noErr;
}

AudioComponentMethod auLookup(SInt16 selector) {
    switch (selector) {
    case kAudioUnitInitializeSelect: return reinterpret_cast<AudioComponentMethod>(auInitialize);
    case kAudioUnitUninitializeSelect: return reinterpret_cast<AudioComponentMethod>(auUninitialize);
    case kAudioUnitGetPropertyInfoSelect: return reinterpret_cast<AudioComponentMethod>(auGetPropertyInfo);
    case kAudioUnitGetPropertySelect: return reinterpret_cast<AudioComponentMethod>(auGetProperty);
    case kAudioUnitSetPropertySelect: return reinterpret_cast<AudioComponentMethod>(auSetProperty);
    case kAudioUnitAddPropertyListenerSelect: return reinterpret_cast<AudioComponentMethod>(auAddPropertyListener);
    case kAudioUnitRemovePropertyListenerSelect: return reinterpret_cast<AudioComponentMethod>(auRemovePropertyListener);
    case kAudioUnitRemovePropertyListenerWithUserDataSelect:
        return reinterpret_cast<AudioComponentMethod>(auRemovePropertyListenerWithUserData);
    case kAudioUnitAddRenderNotifySelect: return reinterpret_cast<AudioComponentMethod>(auAddRenderNotify);
    case kAudioUnitRemoveRenderNotifySelect: return reinterpret_cast<AudioComponentMethod>(auRemoveRenderNotify);
    case kAudioUnitGetParameterSelect: return reinterpret_cast<AudioComponentMethod>(auGetParameter);
    case kAudioUnitSetParameterSelect: return reinterpret_cast<AudioComponentMethod>(auSetParameter);
    case kAudioUnitScheduleParametersSelect: return reinterpret_cast<AudioComponentMethod>(auScheduleParameters);
    case kAudioUnitRenderSelect: return reinterpret_cast<AudioComponentMethod>(auRender);
    case kAudioUnitResetSelect: return reinterpret_cast<AudioComponentMethod>(auReset);
    default: return nullptr;
    }
}

} // namespace

extern "C" __attribute__((visibility("default")))
void *SoundScopeSendFactory(const AudioComponentDescription *inDesc) {
    (void)inDesc;
    auto *au = new SoundScopeSendAU();
    au->interface.Open = auOpen;
    au->interface.Close = auClose;
    au->interface.Lookup = auLookup;
    au->interface.reserved = nullptr;
    return &au->interface;
}
