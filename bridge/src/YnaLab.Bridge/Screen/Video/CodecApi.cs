using System.Runtime.InteropServices;
using SharpGen.Runtime;
using Vortice.MediaFoundation;

namespace YnaLab.Bridge.Screen.Video;

/// <summary>ICodecAPI by hand (Vortice does not wrap it): live settings of a Media Foundation encoder.</summary>
public sealed unsafe class CodecApi : IDisposable
{
    public static readonly Guid RateControlMode = new("1c0608e9-370c-4710-8a58-cb6181c42423");
    public static readonly Guid MeanBitRate = new("f7222374-2144-4815-b550-a37f8e12ee52");
    public static readonly Guid MaxBitRate = new("9651eae4-39b9-4ebf-85ef-d7f444ec7465");
    public static readonly Guid BufferSize = new("0db96574-b6a4-4c8b-8106-3773de0310cd");
    public static readonly Guid QualityVsSpeed = new("98332df8-03cd-476b-89fa-3f9e442dec9f");
    public static readonly Guid LowLatency = new("9c27891a-ed7a-40e1-88e8-b22727a024ee");
    public static readonly Guid GopSize = new("95f31b26-95a4-41aa-9303-246a7fc6eef1");
    public static readonly Guid BPictures = new("8d390aac-dc5c-4200-b57f-814d04babab2");
    public static readonly Guid ForceKeyFrame = new("398c1b98-8353-475a-9ef2-8f265d260345");
    public static readonly Guid MaxQp = new("3daf6f66-a6a7-45e0-a8e5-f2743f46a3a2");
    public static readonly Guid MinQp = new("0ee22c6a-a37c-4568-b5f1-9d4c2b3ab886");
    public static readonly Guid Scenario = new("b28a6e64-3ff9-446a-8a4b-0d7a53413236");
    private static readonly Guid Iid = new("901db4c7-31ce-41a2-85dc-8fa0bf41b8da");

    [StructLayout(LayoutKind.Explicit, Size = 24)]
    private struct Var { [FieldOffset(0)] public ushort Vt; [FieldOffset(8)] public uint Uint; [FieldOffset(8)] public short Bool; }

    private IntPtr _p;

    private CodecApi(IntPtr p) => _p = p;

    public static CodecApi? From(IMFTransform t) =>
        Marshal.QueryInterface(t.NativePointer, in Iid, out var p) == 0 ? new CodecApi(p) : null;

    // vtable: 0-2 IUnknown, 3 IsSupported, 4 IsModifiable, 5 GetParameterRange, 6 GetParameterValues, 7 GetDefaultValue, 8 GetValue, 9 SetValue
    public bool Supported(Guid id) => ((delegate* unmanaged[Stdcall]<IntPtr, Guid*, int>)(*(void***)_p)[3])(_p, &id) == 0;

    public int Set(Guid id, uint v) { var x = new Var { Vt = 19, Uint = v }; return SetRaw(id, &x); }      // VT_UI4
    public int Set(Guid id, bool v) { var x = new Var { Vt = 11, Bool = (short)(v ? -1 : 0) }; return SetRaw(id, &x); } // VT_BOOL

    private int SetRaw(Guid id, Var* v) => ((delegate* unmanaged[Stdcall]<IntPtr, Guid*, Var*, int>)(*(void***)_p)[9])(_p, &id, v);

    public void Dispose() { if (_p != IntPtr.Zero) Marshal.Release(_p); _p = IntPtr.Zero; }
}
