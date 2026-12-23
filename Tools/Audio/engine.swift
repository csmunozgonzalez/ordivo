import Foundation
import CoreML

#if !arch(arm64)
@inline(__always)
private func floatToHalf(_ value: Float) -> UInt16 {
    let bits = value.bitPattern
    let sign = UInt16((bits >> 16) & 0x8000)
    let exp = Int((bits >> 23) & 0xFF) - 127 + 15
    let frac = bits & 0x007F_FFFF
    if exp <= 0 {
        if exp < -10 { return sign }
        let m = (frac | 0x0080_0000) >> UInt32(1 - exp)
        return sign | UInt16((m + 0x0000_1000) >> 13)
    } else if exp >= 31 {
        return sign | 0x7C00 | (frac != 0 ? 0x0200 : 0)
    }
    return sign | UInt16(exp << 10) | UInt16((frac + 0x0000_1000) >> 13)
}

@inline(__always)
private func halfToFloat(_ h: UInt16) -> Float {
    let sign = UInt32(h & 0x8000) << 16
    let exp = UInt32((h >> 10) & 0x1F)
    let frac = UInt32(h & 0x03FF)
    if exp == 0 {
        if frac == 0 { return Float(bitPattern: sign) }
        var f = frac
        var e: Int32 = -14
        while (f & 0x0400) == 0 { f <<= 1; e -= 1 }
        f &= 0x03FF
        return Float(bitPattern: sign | (UInt32(e + 127) << 23) | (f << 13))
    } else if exp == 31 {
        return Float(bitPattern: sign | 0x7F80_0000 | (frac << 13))
    }
    return Float(bitPattern: sign | ((exp + 112) << 23) | (frac << 13))
}
#endif

let base=URL(fileURLWithPath:CommandLine.arguments[1])
let cfg=MLModelConfiguration()
cfg.computeUnits = .cpuOnly
let mel=try MLModel(contentsOf:base.appendingPathComponent("MelSpectrogram.mlmodelc"),configuration:cfg)
let enc=try MLModel(contentsOf:base.appendingPathComponent("AudioEncoder.mlmodelc"),configuration:cfg)
let vocab=try JSONDecoder().decode([String:String].self,from:Data(contentsOf:base.appendingPathComponent("vocab.json")))
func decode(_ x:[Float]) throws -> [[String]]{
 let audio=try MLMultiArray(shape:[240000],dataType:.float16)
 #if arch(arm64)
 let p=audio.dataPointer.assumingMemoryBound(to:Float16.self)
 for i in 0..<240000 {p[i]=i<x.count ? Float16(x[i]) : 0}
 #else
 let p=audio.dataPointer.assumingMemoryBound(to:UInt16.self)
 for i in 0..<240000 {p[i]=i<x.count ? floatToHalf(x[i]) : 0}
 #endif
 let m=try mel.prediction(from:MLDictionaryFeatureProvider(dictionary:["audio":audio])).featureValue(for:"melspectrogram_features")!
 let s=try MLMultiArray(shape:[1,1,1,1],dataType:.float16);s[0]=1
 let y=try enc.prediction(from:MLDictionaryFeatureProvider(dictionary:["melspectrogram_features":m,"input_1":s])).featureValue(for:"ctc_head_raw_output")!.multiArrayValue!
 let strides=y.strides.map{$0.intValue}
 let n=min(188,(x.count+1279)/1280+2)
 var ids=[Int](repeating:16384,count:n)
 #if arch(arm64)
 var val=[Float16](repeating:-Float16.infinity,count:n)
 let a=y.dataPointer.assumingMemoryBound(to:Float16.self)
 for j in 0...16384 {let off=j*strides[1];for i in 0..<n {let v=a[off+i*strides[3]];if v>val[i]{val[i]=v;ids[i]=j}}}
 #else
 var val=[Float](repeating:-Float.infinity,count:n)
 let a=y.dataPointer.assumingMemoryBound(to:UInt16.self)
 for j in 0...16384 {let off=j*strides[1];for i in 0..<n {let v=halfToFloat(a[off+i*strides[3]]);if v>val[i]{val[i]=v;ids[i]=j}}}
 #endif
 var last = -1,res=[[String]]()
 for (i,j) in ids.enumerated() {if j != last && j != 16384 {res.append([String(i),vocab[String(j)] ?? ""])};last=j}
 return res
}

while let path=readLine(){
 do {
 try autoreleasepool {
 let data=try Data(contentsOf:URL(fileURLWithPath:path))
 let x=data.withUnsafeBytes{Array($0.bindMemory(to:Float.self))}
 let r=try decode(x)
 print(String(decoding:try JSONEncoder().encode(r),as:UTF8.self))
 }
 } catch {print("null")}
 fflush(stdout)
}
