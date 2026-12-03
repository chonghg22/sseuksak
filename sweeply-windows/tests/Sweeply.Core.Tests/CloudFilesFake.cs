using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Sweeply.Core.Tests;

/// <summary>
/// Cloud Files API(cldapi)로 임시 폴더에 가짜 동기화 루트를 등록하고 placeholder를 만든다(관리자 불필요).
/// 내려받기 요청(FETCH_DATA 콜백)이 오면 <see cref="FetchCount"/>가 늘어난다 — Sweeply가 placeholder를 "열지 않았는지"를 이것으로 본다.
/// 끝나면 연결을 끊고 등록을 지운다(임시 폴더는 <see cref="TempArea"/>가 치운다).
/// </summary>
internal sealed unsafe partial class CloudFilesFake : IDisposable
{
    private static int s_fetchCount;
    public static int FetchCount => Volatile.Read(ref s_fetchCount);

    public string Root { get; }
    private long _connectionKey;
    private bool _registered;
    private readonly List<nint> _allocs = [];

    private CloudFilesFake(string root) => Root = root;

    /// <summary>등록에 실패하면 null과 HRESULT(이 환경에 Cloud Files 필터가 없을 때 등).</summary>
    public static CloudFilesFake? TryCreate(string root, out int hr)
    {
        Directory.CreateDirectory(root);
        var f = new CloudFilesFake(root);
        hr = f.Register();
        if (hr < 0)
        {
            f.Dispose();
            return null;
        }
        return f;
    }

    private nint Str(string s)
    {
        var p = Marshal.StringToHGlobalUni(s);
        _allocs.Add(p);
        return p;
    }

    private int Register()
    {
        byte[] identity = "sweeply-test-root"u8.ToArray();
        fixed (byte* id = identity)
        {
            var reg = new CF_SYNC_REGISTRATION
            {
                StructSize = (uint)sizeof(CF_SYNC_REGISTRATION),
                ProviderName = Str("SweeplyTestCloud"),
                ProviderVersion = Str("1.0"),
                SyncRootIdentity = (nint)id,
                SyncRootIdentityLength = (uint)identity.Length,
                ProviderId = new Guid("6d1b7b2e-3f0a-4c55-9b7e-5a8e2f0c9d41"),
            };
            var pol = new CF_SYNC_POLICIES
            {
                StructSize = (uint)sizeof(CF_SYNC_POLICIES),
                HydrationPrimary = 2,   // CF_HYDRATION_POLICY_FULL
                PopulationPrimary = 3,  // CF_POPULATION_POLICY_ALWAYS_FULL(폴더 채우기 콜백 없음)
            };
            int hr = CfRegisterSyncRoot(Root, &reg, &pol, 0);
            if (hr < 0) return hr;
            _registered = true;
        }
        var table = stackalloc CF_CALLBACK_REGISTRATION[2];
        table[0] = new CF_CALLBACK_REGISTRATION { Type = 0 /* FETCH_DATA */, Callback = (nint)(delegate* unmanaged<nint, nint, void>)&OnFetchData };
        table[1] = new CF_CALLBACK_REGISTRATION { Type = -1 /* NONE(끝) */, Callback = 0 };
        long key;
        int c = CfConnectSyncRoot(Root, table, 0, 0, &key);
        if (c < 0) return c;
        _connectionKey = key;
        return 0;
    }

    [UnmanagedCallersOnly]
    private static void OnFetchData(nint callbackInfo, nint callbackParameters) => Interlocked.Increment(ref s_fetchCount);

    /// <summary>내용이 로컬에 없는(dehydrated) placeholder 파일을 만든다. 논리 크기는 <paramref name="size"/>.</summary>
    public string CreateCloudOnlyFile(string name, long size)
    {
        byte[] identity = System.Text.Encoding.UTF8.GetBytes("id:" + name);
        long now = DateTime.Now.ToFileTime();
        fixed (byte* id = identity)
        {
            var info = new CF_PLACEHOLDER_CREATE_INFO
            {
                RelativeFileName = Str(name),
                FsMetadata = new CF_FS_METADATA
                {
                    CreationTime = now, LastAccessTime = now, LastWriteTime = now, ChangeTime = now,
                    FileAttributes = 0x80, // FILE_ATTRIBUTE_NORMAL
                    FileSize = size,
                },
                FileIdentity = (nint)id,
                FileIdentityLength = (uint)identity.Length,
                Flags = 0x2, // MARK_IN_SYNC
            };
            int hr = CfCreatePlaceholders(Root, &info, 1, 0, out _);
            if (hr < 0 || info.Result < 0) throw new InvalidOperationException($"placeholder를 만들지 못함(0x{hr:X8}, 0x{info.Result:X8})");
        }
        return Path.Combine(Root, name);
    }

    /// <summary>보통 파일을 만들고 placeholder로 바꾼다(내려받기를 마친 동기화 파일과 같은 상태: 속성은 보통, 클라우드 reparse tag만 있음).</summary>
    public string CreateHydratedFile(string name, int size)
    {
        string path = Path.Combine(Root, name);
        File.WriteAllBytes(path, new byte[size]);
        byte[] identity = System.Text.Encoding.UTF8.GetBytes("id:" + name);
        using (var h = File.OpenHandle(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        fixed (byte* id = identity)
        {
            int hr = CfConvertToPlaceholder(h, id, (uint)identity.Length, 0x1 /* MARK_IN_SYNC */, out _, 0);
            if (hr < 0) throw new InvalidOperationException($"placeholder로 바꾸지 못함(0x{hr:X8})");
        }
        return path;
    }

    public void Dispose()
    {
        if (_connectionKey != 0) CfDisconnectSyncRoot(_connectionKey);
        _connectionKey = 0;
        if (_registered) CfUnregisterSyncRoot(Root);
        _registered = false;
        foreach (var p in _allocs) Marshal.FreeHGlobal(p);
        _allocs.Clear();
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CF_SYNC_REGISTRATION
    {
        public uint StructSize;
        public nint ProviderName;
        public nint ProviderVersion;
        public nint SyncRootIdentity;
        public uint SyncRootIdentityLength;
        public nint FileIdentity;
        public uint FileIdentityLength;
        public Guid ProviderId;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CF_SYNC_POLICIES
    {
        public uint StructSize;
        public ushort HydrationPrimary;
        public ushort HydrationModifier;
        public ushort PopulationPrimary;
        public ushort PopulationModifier;
        public uint InSync;
        public uint HardLink;
        public uint PlaceholderManagement;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CF_CALLBACK_REGISTRATION
    {
        public int Type;
        public nint Callback;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CF_FS_METADATA
    {
        public long CreationTime;
        public long LastAccessTime;
        public long LastWriteTime;
        public long ChangeTime;
        public uint FileAttributes;
        public long FileSize;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct CF_PLACEHOLDER_CREATE_INFO
    {
        public nint RelativeFileName;
        public CF_FS_METADATA FsMetadata;
        public nint FileIdentity;
        public uint FileIdentityLength;
        public uint Flags;
        public int Result;
        public long CreateUsn;
    }

    [LibraryImport("cldapi.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int CfRegisterSyncRoot(string syncRootPath, CF_SYNC_REGISTRATION* registration, CF_SYNC_POLICIES* policies, uint flags);

    [LibraryImport("cldapi.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int CfUnregisterSyncRoot(string syncRootPath);

    [LibraryImport("cldapi.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int CfConnectSyncRoot(string syncRootPath, CF_CALLBACK_REGISTRATION* callbackTable, nint callbackContext, uint flags, long* connectionKey);

    [LibraryImport("cldapi.dll")]
    private static partial int CfDisconnectSyncRoot(long connectionKey);

    [LibraryImport("cldapi.dll", StringMarshalling = StringMarshalling.Utf16)]
    private static partial int CfCreatePlaceholders(string baseDirectoryPath, CF_PLACEHOLDER_CREATE_INFO* placeholderArray, uint placeholderCount, uint createFlags, out uint entriesProcessed);

    [LibraryImport("cldapi.dll")]
    private static partial int CfConvertToPlaceholder(SafeFileHandle fileHandle, void* fileIdentity, uint fileIdentityLength, uint convertFlags, out long convertUsn, nint overlapped);
}
