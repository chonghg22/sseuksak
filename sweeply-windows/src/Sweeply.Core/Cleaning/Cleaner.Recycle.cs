using System.Runtime.InteropServices;
using Microsoft.Win32;
using Sweeply.Core.Native;

namespace Sweeply.Core;

internal enum TrashOutcome { Recycled, DeletedPermanently, Failed }

internal readonly record struct TrashResult(TrashOutcome Outcome, string? Reason = null);

/// <summary>휴지통 이동 방법. 앱은 <see cref="ShellTrasher"/>(IFileOperation), 시험은 임시 폴더로 옮기는 가짜를 넣는다.</summary>
internal interface ITrasher
{
    /// <summary>휴지통으로 옮길 수 있으면 null, 아니면 건너뛸 이유(옮기지 않는다 — 절대 영구 삭제로 대체하지 않는다).</summary>
    string? CanRecycle(string finalPath, long size);
    TrashResult MoveToRecycleBin(GuardedItem item);
}

/// <summary>
/// 셸 휴지통으로 옮긴다(IFileOperation, STA 스레드). 조용한 영구 삭제 3중 대응:
/// ① <see cref="CanRecycle"/>: 고정 로컬 드라이브이고 <c>SHQueryRecycleBin</c>이 되고, 그 볼륨의 휴지통이 꺼져 있지 않으며(NukeOnDelete)
///    파일이 휴지통 최대 크기보다 작을 때만.
/// ② <c>FOFX_RECYCLEONDELETE | FOF_ALLOWUNDO | FOF_WANTNUKEWARNING</c> — 영구 삭제가 될 상황이면 OS가 묻는다.
/// ③ <c>IFileOperationProgressSink.PostDeleteItem</c>의 <c>psiNewlyCreated</c>가 null이면 휴지통에 안 간 것 → 결과에 적는다.
/// 긴 경로(259자 초과)는 셸이 다루지 못하므로 PathGuard 단계에서 이미 건너뛴다.
/// </summary>
internal sealed class ShellTrasher : ITrasher
{
    private const uint FOF_SILENT = 0x0004;
    private const uint FOF_NOCONFIRMATION = 0x0010;
    private const uint FOF_ALLOWUNDO = 0x0040;
    private const uint FOF_NOCONFIRMMKDIR = 0x0200;
    private const uint FOF_NOERRORUI = 0x0400;
    private const uint FOF_WANTNUKEWARNING = 0x4000;
    private const uint FOFX_RECYCLEONDELETE = 0x00080000;
    private const uint FOFX_EARLYFAILURE = 0x00100000;

    public string? CanRecycle(string finalPath, long size)
    {
        if (finalPath.Length > PathSyntax.MaxPathLength) return "경로가 너무 김(휴지통이 다루지 못함)";
        string root = PathSyntax.DriveRoot(finalPath);
        if (Win32.GetDriveType(root) != Win32.DRIVE_FIXED) return "고정 로컬 드라이브가 아니라 휴지통을 쓸 수 없음";
        var info = new Win32.SHQUERYRBINFO { cbSize = (uint)Marshal.SizeOf<Win32.SHQUERYRBINFO>() };
        if (Win32.SHQueryRecycleBin(root, ref info) != 0) return "이 드라이브의 휴지통을 확인할 수 없음";
        var policy = RecycleBinPolicy.For(root);
        if (policy.NukeOnDelete) return "이 드라이브는 휴지통이 꺼져 있어 옮기지 않음(영구 삭제 방지)";
        if (policy.MaxCapacityBytes is { } max && size > max) return "휴지통 최대 크기보다 커서 옮기지 않음(영구 삭제 방지)";
        return null;
    }

    public TrashResult MoveToRecycleBin(GuardedItem item)
    {
        TrashResult result = new(TrashOutcome.Failed, "휴지통으로 옮기지 못함");
        var thread = new Thread(() => result = MoveOnSta(item.FinalPath)) { IsBackground = true, Name = "Sweeply recycle" };
        thread.SetApartmentState(ApartmentState.STA);
        thread.Start();
        thread.Join();
        return result;
    }

    private static TrashResult MoveOnSta(string path)
    {
        IFileOperation? op = null;
        IShellItem? shellItem = null;
        try
        {
            var clsid = new Guid("3ad05575-8857-4850-9277-11b85bdb8e09");
            var type = Type.GetTypeFromCLSID(clsid, throwOnError: true)!;
            op = (IFileOperation)Activator.CreateInstance(type)!;
            op.SetOperationFlags(FOF_SILENT | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_NOCONFIRMMKDIR | FOF_ALLOWUNDO
                                 | FOF_WANTNUKEWARNING | FOFX_RECYCLEONDELETE | FOFX_EARLYFAILURE);
            var iid = typeof(IShellItem).GUID;
            int hr = SHCreateItemFromParsingName(path, 0, ref iid, out shellItem);
            if (hr != 0 || shellItem is null) return new(TrashOutcome.Failed, $"셸 항목을 만들 수 없음(0x{hr:X8})");
            var sink = new Sink();
            op.DeleteItem(shellItem, sink);
            op.PerformOperations();
            if (op.GetAnyOperationsAborted()) return new(TrashOutcome.Failed, "취소됨");
            if (!sink.Called) return new(TrashOutcome.Failed, "결과를 확인할 수 없음");
            // 성공 HRESULT에는 COPYENGINE_S_*(예: 0x00270008)도 있다 — 음수만 실패
            if (sink.Result < 0) return new(TrashOutcome.Failed, HResultReason(sink.Result));
            if (FileWalker.Stat(path) is not null) return new(TrashOutcome.Failed, "옮겨지지 않음(원래 자리에 남아 있음)");
            return sink.Recycled ? new(TrashOutcome.Recycled) : new(TrashOutcome.DeletedPermanently);
        }
        catch (COMException e)
        {
            return new(TrashOutcome.Failed, HResultReason(e.HResult));
        }
        finally
        {
            if (shellItem is not null) Marshal.ReleaseComObject(shellItem);
            if (op is not null) Marshal.ReleaseComObject(op);
        }
    }

    private static string HResultReason(int hr) => (hr & 0xFFFF) switch
    {
        Win32.ERROR_SHARING_VIOLATION or Win32.ERROR_LOCK_VIOLATION => "사용 중",
        Win32.ERROR_ACCESS_DENIED => "권한 없음",
        Win32.ERROR_FILENAME_EXCED_RANGE => "경로가 너무 김",
        _ => $"휴지통으로 옮기지 못함(0x{hr:X8})",
    };

    private sealed class Sink : IFileOperationProgressSink
    {
        public bool Called;
        public bool Recycled;
        public int Result;

        public int StartOperations() => 0;
        public int FinishOperations(int hrResult) => 0;
        public int PreRenameItem(uint dwFlags, IShellItem psiItem, string? pszNewName) => 0;
        public int PostRenameItem(uint dwFlags, IShellItem psiItem, string? pszNewName, int hrRename, IShellItem? psiNewlyCreated) => 0;
        public int PreMoveItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, string? pszNewName) => 0;
        public int PostMoveItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, string? pszNewName, int hrMove, IShellItem? psiNewlyCreated) => 0;
        public int PreCopyItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, string? pszNewName) => 0;
        public int PostCopyItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, string? pszNewName, int hrCopy, IShellItem? psiNewlyCreated) => 0;
        public int PreDeleteItem(uint dwFlags, IShellItem psiItem) => 0;
        public int PostDeleteItem(uint dwFlags, IShellItem psiItem, int hrDelete, IShellItem? psiNewlyCreated)
        {
            Called = true;
            Result = hrDelete;
            Recycled = psiNewlyCreated is not null;
            return 0;
        }
        public int PreNewItem(uint dwFlags, IShellItem psiDestinationFolder, string? pszNewName) => 0;
        public int PostNewItem(uint dwFlags, IShellItem psiDestinationFolder, string? pszNewName, string? pszTemplateName, uint dwFileAttributes, int hrNew, IShellItem? psiNewItem) => 0;
        public int UpdateProgress(uint iWorkTotal, uint iWorkSoFar) => 0;
        public int ResetTimer() => 0;
        public int PauseTimer() => 0;
        public int ResumeTimer() => 0;
    }

#pragma warning disable SYSLIB1054 // 셸 COM 객체를 돌려받으므로 기존 DllImport 마샬링을 쓴다
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = true)]
    private static extern int SHCreateItemFromParsingName(string pszPath, nint pbc, ref Guid riid,
        [MarshalAs(UnmanagedType.Interface)] out IShellItem? ppv);
#pragma warning restore SYSLIB1054

    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem
    {
        void BindToHandler(nint pbc, ref Guid bhid, ref Guid riid, out nint ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, out nint ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }

    [ComImport, Guid("947aab5f-0a5c-4c13-b4d6-4bf7836fc9f8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOperation
    {
        uint Advise(IFileOperationProgressSink pfops);
        void Unadvise(uint dwCookie);
        void SetOperationFlags(uint dwOperationFlags);
        void SetProgressMessage([MarshalAs(UnmanagedType.LPWStr)] string pszMessage);
        void SetProgressDialog([MarshalAs(UnmanagedType.IUnknown)] object popd);
        void SetProperties([MarshalAs(UnmanagedType.IUnknown)] object pproparray);
        void SetOwnerWindow(nint hwndOwner);
        void ApplyPropertiesToItem(IShellItem psiItem);
        void ApplyPropertiesToItems([MarshalAs(UnmanagedType.IUnknown)] object punkItems);
        void RenameItem(IShellItem psiItem, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName, IFileOperationProgressSink? pfopsItem);
        void RenameItems([MarshalAs(UnmanagedType.IUnknown)] object pUnkItems, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName);
        void MoveItem(IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string? pszNewName, IFileOperationProgressSink? pfopsItem);
        void MoveItems([MarshalAs(UnmanagedType.IUnknown)] object punkItems, IShellItem psiDestinationFolder);
        void CopyItem(IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string? pszCopyName, IFileOperationProgressSink? pfopsItem);
        void CopyItems([MarshalAs(UnmanagedType.IUnknown)] object punkItems, IShellItem psiDestinationFolder);
        void DeleteItem(IShellItem psiItem, IFileOperationProgressSink? pfopsItem);
        void DeleteItems([MarshalAs(UnmanagedType.IUnknown)] object punkItems);
        void NewItem(IShellItem psiDestinationFolder, uint dwFileAttributes, [MarshalAs(UnmanagedType.LPWStr)] string pszName,
            [MarshalAs(UnmanagedType.LPWStr)] string? pszTemplateName, IFileOperationProgressSink? pfopsItem);
        void PerformOperations();
        [return: MarshalAs(UnmanagedType.Bool)]
        bool GetAnyOperationsAborted();
    }

    [ComImport, Guid("04b0f1a7-9490-44bc-96e1-4296a31252e2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOperationProgressSink
    {
        [PreserveSig] int StartOperations();
        [PreserveSig] int FinishOperations(int hrResult);
        [PreserveSig] int PreRenameItem(uint dwFlags, IShellItem psiItem, [MarshalAs(UnmanagedType.LPWStr)] string? pszNewName);
        [PreserveSig] int PostRenameItem(uint dwFlags, IShellItem psiItem, [MarshalAs(UnmanagedType.LPWStr)] string? pszNewName, int hrRename, IShellItem? psiNewlyCreated);
        [PreserveSig] int PreMoveItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string? pszNewName);
        [PreserveSig] int PostMoveItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string? pszNewName, int hrMove, IShellItem? psiNewlyCreated);
        [PreserveSig] int PreCopyItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string? pszNewName);
        [PreserveSig] int PostCopyItem(uint dwFlags, IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string? pszNewName, int hrCopy, IShellItem? psiNewlyCreated);
        [PreserveSig] int PreDeleteItem(uint dwFlags, IShellItem psiItem);
        [PreserveSig] int PostDeleteItem(uint dwFlags, IShellItem psiItem, int hrDelete, IShellItem? psiNewlyCreated);
        [PreserveSig] int PreNewItem(uint dwFlags, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string? pszNewName);
        [PreserveSig] int PostNewItem(uint dwFlags, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string? pszNewName, [MarshalAs(UnmanagedType.LPWStr)] string? pszTemplateName, uint dwFileAttributes, int hrNew, IShellItem? psiNewItem);
        [PreserveSig] int UpdateProgress(uint iWorkTotal, uint iWorkSoFar);
        [PreserveSig] int ResetTimer();
        [PreserveSig] int PauseTimer();
        [PreserveSig] int ResumeTimer();
    }
}

/// <summary>볼륨별 휴지통 설정(읽기 전용): <c>HKCU\…\Explorer\BitBucket\Volume\{GUID}</c>의 NukeOnDelete · MaxCapacity(MB).</summary>
public readonly record struct RecycleBinPolicy(bool NukeOnDelete, long? MaxCapacityBytes)
{
    public static RecycleBinPolicy For(string driveRoot)
    {
        try
        {
            var volume = Win32.VolumeGuidPath(driveRoot); // \\?\Volume{guid}\
            int open = volume?.IndexOf('{') ?? -1, close = volume?.IndexOf('}') ?? -1;
            if (volume is null || open < 0 || close < open) return new(false, null);
            string guid = volume[open..(close + 1)];
            using var k = Registry.CurrentUser.OpenSubKey($@"Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\{guid}");
            if (k is null) return new(false, null);
            bool nuke = k.GetValue("NukeOnDelete") is int n && n != 0;
            long? max = k.GetValue("MaxCapacity") is int m && m > 0 ? m * 1024L * 1024L : null;
            return new(nuke, max);
        }
        catch (Exception e) when (e is System.Security.SecurityException or UnauthorizedAccessException or IOException)
        {
            return new(false, null);
        }
    }
}
