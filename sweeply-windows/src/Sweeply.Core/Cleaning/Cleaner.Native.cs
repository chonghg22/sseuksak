using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace Sweeply.Core;

// 지우기 호출은 이 파일(과 Cleaner.Recycle.cs)에만 있다. 저장소 시험(SafetyRulesTests)이 다른 곳에 없는지 확인한다.
public sealed partial class Cleaner
{
    private static unsafe partial class DeleteNative
    {
        private const int FileDispositionInfo = 4;
        private const int FileDispositionInfoEx = 21;
        private const int FileBasicInfo = 0;

        private const uint FILE_DISPOSITION_FLAG_DELETE = 0x1;
        private const uint FILE_DISPOSITION_FLAG_POSIX_SEMANTICS = 0x2;
        private const uint FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE = 0x10;

        private const int ERROR_INVALID_FUNCTION = 1;
        private const int ERROR_NOT_SUPPORTED = 50;
        private const int ERROR_INVALID_PARAMETER = 87;
        private const int ERROR_ACCESS_DENIED = 5;

        [StructLayout(LayoutKind.Sequential)]
        private struct FILE_BASIC_INFO
        {
            public long CreationTime, LastAccessTime, LastWriteTime, ChangeTime;
            public uint FileAttributes;
        }

        [LibraryImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool SetFileInformationByHandle(SafeFileHandle hFile, int fileInformationClass, void* lpFileInformation, uint dwBufferSize);

        [LibraryImport("kernel32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static partial bool GetFileInformationByHandleEx(SafeFileHandle hFile, int fileInformationClass, void* lpFileInformation, uint dwBufferSize);

        /// <summary>
        /// 연 핸들에 "닫을 때 지움"을 건다. 핸들이 링크(reparse point)를 가리키면 링크만 지워진다(대상은 그대로).
        /// POSIX 방식(이름이 바로 사라짐) + 읽기 전용 무시를 먼저 쓰고, 지원하지 않는 파일 시스템이면 읽기 전용을 풀고 옛 방식으로.
        /// 성공하면 0, 아니면 Win32 오류 코드.
        /// </summary>
        public static int MarkForDeletion(SafeFileHandle handle)
        {
            uint flags = FILE_DISPOSITION_FLAG_DELETE | FILE_DISPOSITION_FLAG_POSIX_SEMANTICS | FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE;
            if (SetFileInformationByHandle(handle, FileDispositionInfoEx, &flags, sizeof(uint))) return 0;
            int err = Marshal.GetLastPInvokeError();
            if (err is not (ERROR_INVALID_PARAMETER or ERROR_NOT_SUPPORTED or ERROR_INVALID_FUNCTION or ERROR_ACCESS_DENIED)) return err;

            // 옛 방식: 읽기 전용 속성이 있으면 먼저 푼다(캐시 폴더 안 항목에만 온다)
            FILE_BASIC_INFO basic;
            if (GetFileInformationByHandleEx(handle, FileBasicInfo, &basic, (uint)sizeof(FILE_BASIC_INFO))
                && (basic.FileAttributes & 0x1) != 0)
            {
                var updated = new FILE_BASIC_INFO { FileAttributes = (basic.FileAttributes & ~0x1u) | (basic.FileAttributes == 0x1 ? 0x80u : 0) };
                SetFileInformationByHandle(handle, FileBasicInfo, &updated, (uint)sizeof(FILE_BASIC_INFO));
            }
            byte delete = 1;
            if (SetFileInformationByHandle(handle, FileDispositionInfo, &delete, 1)) return 0;
            return Marshal.GetLastPInvokeError();
        }
    }
}
