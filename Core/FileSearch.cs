using System;
using System.IO;
using System.Collections;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace WinOptimizer {
    public sealed class FileEntry {
        public string FullName { get; internal set; }
        public string Name { get { return FullName.Substring(FullName.LastIndexOf('\\') + 1); } }
        public string DirectoryName { get { return FullName.Substring(0, FullName.LastIndexOf('\\')); } }
        public long Length { get; internal set; }
        internal DateTime CreatedUtc;
        public DateTime LastWriteTimeUtc { get; internal set; }
        public DateTime LastWriteTime { get { return LastWriteTimeUtc.ToLocalTime(); } }
    }

    public static class FileSearch {
        const uint Directory = 16, SystemFile = 4, Reparse = 1024;
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct FindData {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
            public uint SizeHigh, SizeLow, Reserved0, Reserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string Name;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst=14)] public string ShortName;
        }
        [StructLayout(LayoutKind.Sequential)]
        struct FileInfoNative {
            public uint Attributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Modified;
            public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
        }
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern IntPtr FindFirstFileW(string pattern, out FindData item);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern bool FindNextFileW(IntPtr handle, out FindData item);
        [DllImport("kernel32.dll")] static extern bool FindClose(IntPtr handle);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern uint GetFileAttributesW(string path);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern SafeFileHandle CreateFileW(string path, uint access, uint share, IntPtr security, uint mode, uint flags, IntPtr template);
        [DllImport("kernel32.dll", SetLastError=true)]
        static extern bool GetFileInformationByHandle(SafeFileHandle h, out FileInfoNative info);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        static extern uint GetFinalPathNameByHandleW(SafeFileHandle h, StringBuilder path, uint size, uint flags);

        static long Combine(uint high, uint low) { return ((long)high << 32) | low; }
        static DateTime Time(System.Runtime.InteropServices.ComTypes.FILETIME t) {
            return DateTime.FromFileTimeUtc(Combine((uint)t.dwHighDateTime,(uint)t.dwLowDateTime));
        }
        static readonly HashSet<string> Excluded = new HashSet<string>(StringComparer.OrdinalIgnoreCase) {
            "$Recycle.Bin", "System Volume Information", "WindowsApps", "Windows.old", "$WINDOWS.~BT", "$WINDOWS.~WS",
            "Windows", "Program Files", "Program Files (x86)", "ProgramData", "Recovery", "pagefile.sys", "hiberfil.sys", "swapfile.sys", "bootmgr", "Boot", "EFI"
        };
        static bool LocalPath(string p) {
            if (String.IsNullOrEmpty(p) || p.Length < 3 || !((p[0]>='A' && p[0]<='Z') || (p[0]>='a' && p[0]<='z')) || p[1] != ':' || p[2] != '\\') return false;
            if (p.IndexOf(@"\\",StringComparison.Ordinal) >= 0) return false;
            foreach (char ch in p) if (Char.IsControl(ch)) return false;
            foreach (string part in p.Substring(3).Split('\\')) {
                if (part == "." || part == ".." || part.EndsWith(".") || part.EndsWith(" ") ||
                    part.IndexOfAny(new char[]{':','/','*','?','"','<','>','|'}) >= 0 || Excluded.Contains(part)) return false;
            }
            return true;
        }
        static bool ProtectedPrefix(string path, string[] roots) {
            foreach (string root in roots) {
                if (String.IsNullOrEmpty(root)) continue;
                string prefix = root.TrimEnd('\\');
                if (path.Equals(prefix,StringComparison.OrdinalIgnoreCase) || path.StartsWith(prefix+"\\",StringComparison.OrdinalIgnoreCase)) return true;
            }
            return false;
        }
        public static bool IsProtected(string path, string[] roots) {
            if (!LocalPath(path) || ProtectedPrefix(path,roots)) return true;
            string current = path.TrimEnd('\\');
            while (current.Length > 2) {
                uint attr = GetFileAttributesW(@"\\?\" + current);
                if (attr == UInt32.MaxValue || (attr & (Reparse|SystemFile)) != 0) return true;
                current = current.Substring(0,current.LastIndexOf('\\'));
            }
            return false;
        }
        public static bool CanScan(string root,string[] roots) {
            if (!LocalPath(root)) return false;
            DriveType drive = new DriveInfo(root.Substring(0,3)).DriveType;
            if (drive != DriveType.Fixed && drive != DriveType.Removable && drive != DriveType.Ram) return false;
            if (IsProtected(root,roots)) return false;
            uint attr=GetFileAttributesW(@"\\?\" + root);
            return attr != UInt32.MaxValue && (attr & (Directory|Reparse|SystemFile)) == Directory;
        }
        public static List<FileEntry> Scan(string root,long minimum,int maximum,string[] roots,IDictionary state) {
            if (!CanScan(root,roots)) throw new IOException("⟦ProtectedFoldersCannotBeScanned⟧");
            var result = new List<FileEntry>();
            var directories = new Stack<string>();
            directories.Push(root.TrimEnd('\\'));
            int visited=0, matched=0, skipped=0, inspected=0;
            Comparison<FileEntry> order = delegate(FileEntry a, FileEntry b) {
                int cmp = b.Length.CompareTo(a.Length);
                return cmp != 0 ? cmp : StringComparer.OrdinalIgnoreCase.Compare(a.FullName,b.FullName);
            };
            while (directories.Count > 0 && !(bool)state["Cancel"]) {
                string dir = directories.Pop();
                if (IsProtected(dir.Length == 2 ? dir+"\\" : dir,roots)) { skipped++; continue; }
                visited++;
                FindData f;
                IntPtr handle=FindFirstFileW(@"\\?\"+dir+@"\*",out f);
                if (handle == new IntPtr(-1)) { skipped++; continue; }
                try {
                    do {
                        if ((bool)state["Cancel"]) break;
                        if ((++inspected & 255) == 0) state["Progress"] = "⟦FoldersScanned⟧"+visited+"⟦FilesFound⟧"+matched;
                        if (f.Name == "." || f.Name == ".." || Excluded.Contains(f.Name) || (f.Attributes & (Reparse|SystemFile)) != 0) continue;
                        string path=dir+"\\"+f.Name;
                        if ((f.Attributes & Directory) != 0) {
                            if (!ProtectedPrefix(path,roots)) directories.Push(path);
                        } else {
                            long length=Combine(f.SizeHigh,f.SizeLow);
                            if (length < minimum) continue;
                            matched++;
                            result.Add(new FileEntry { FullName=path, CreatedUtc=Time(f.Created), Length=length, LastWriteTimeUtc=Time(f.Modified) });
                            if (maximum > 0 && result.Count == maximum*2) {
                                result.Sort(order); result.RemoveRange(maximum,result.Count-maximum);
                            }
                        }
                    } while (FindNextFileW(handle,out f));
                    if (!(bool)state["Cancel"] && Marshal.GetLastWin32Error() != 18) skipped++;
                } finally { FindClose(handle); }
            }
            if ((bool)state["Cancel"]) { result.Clear(); matched=0; }
            else if (maximum > 0) {
                result.Sort(order);
                if (result.Count > maximum) result.RemoveRange(maximum,result.Count-maximum);
            }
            state["Matched"]=matched; state["Skipped"]=skipped;
            state["Progress"]="⟦FoldersScanned⟧"+visited+"⟦FilesFound⟧"+matched;
            return result;
        }

        static FileStream OpenSnapshot(FileEntry entry,string[] roots,bool allowMove,bool permanent=false) {
            if (IsProtected(entry.FullName,roots)) throw new IOException("⟦ProtectedOrMissing⟧");
            SafeFileHandle handle=CreateFileW(@"\\?\"+entry.FullName,permanent ? 0x80010000u : 0x80000000u,allowMove ? 5u : 1u,IntPtr.Zero,3,0x08200000,IntPtr.Zero);
            try {
                if (handle.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
                FileInfoNative info;
                if (!GetFileInformationByHandle(handle,out info)) throw new Win32Exception(Marshal.GetLastWin32Error());
                var path=new StringBuilder(32768);
                uint length=GetFinalPathNameByHandleW(handle,path,(uint)path.Capacity,0);
                if (length==0 || length>=path.Capacity || !String.Equals(path.ToString(),@"\\?\"+entry.FullName,StringComparison.OrdinalIgnoreCase) ||
                    (info.Attributes & (Reparse|SystemFile|Directory)) != 0 || info.Links != 1 ||
                    Time(info.Created)!=entry.CreatedUtc || Combine(info.SizeHigh,info.SizeLow)!=entry.Length || Time(info.Modified)!=entry.LastWriteTimeUtc) throw new IOException("⟦ChangedOrLinked⟧");
                return new FileStream(handle,FileAccess.Read,65536,false);
            } catch { handle.Dispose(); throw; }
        }
        static string HashStream(Stream stream,long limit,IDictionary state) {
            if ((bool)state["Cancel"]) throw new OperationCanceledException();
            stream.Position=0;
            using (var sha=SHA256.Create()) {
                long remaining=limit>0 ? Math.Min(limit,stream.Length) : stream.Length;
                byte[] buffer=new byte[(int)Math.Min(262144,Math.Max(1,remaining))];
                while (remaining>0) {
                    if ((bool)state["Cancel"]) throw new OperationCanceledException();
                    int count=stream.Read(buffer,0,(int)Math.Min(buffer.Length,remaining));
                    if (count==0) throw new EndOfStreamException();
                    sha.TransformBlock(buffer,0,count,null,0);
                    remaining-=count;
                }
                sha.TransformFinalBlock(buffer,0,0);
                return BitConverter.ToString(sha.Hash);
            }
        }
        public static string Hash(FileEntry entry,long limit,string[] roots,IDictionary state) {
            using (var stream=OpenSnapshot(entry,roots,false)) return HashStream(stream,limit,state);
        }
        static bool EqualBytes(Stream a,Stream b,IDictionary state) {
            if (a.Length != b.Length) return false;
            a.Position=0; b.Position=0;
            byte[] av=new byte[65536], bv=new byte[65536];
            int n;
            while ((n=a.Read(av,0,av.Length))>0) {
                if ((bool)state["Cancel"]) throw new OperationCanceledException();
                for(int offset=0;offset<n;) {
                    int read=b.Read(bv,offset,n-offset);
                    if (read==0) return false;
                    offset+=read;
                }
                for(int i=0;i<n;i++) if (av[i]!=bv[i]) return false;
            }
            return true;
        }
        public static bool Equal(FileEntry a,FileEntry b,string[] roots,IDictionary state) {
            using (var first=OpenSnapshot(a,roots,false))
            using (var second=OpenSnapshot(b,roots,false)) return EqualBytes(first,second,state);
        }
        [DllImport("kernel32.dll",SetLastError=true)]
        static extern bool SetFileInformationByHandle(SafeFileHandle h,int kind,ref byte data,uint size);

        public static void Recycle(FileEntry entry,FileEntry keeper,string expectedHash,string[] roots,IDictionary state) {
            Remove(entry,keeper,expectedHash,roots,state,false);
        }

        public static void Remove(FileEntry entry,FileEntry keeper,string expectedHash,string[] roots,IDictionary state,bool permanent) {
            if ((bool)state["Cancel"]) throw new OperationCanceledException();
            if (!permanent && new DriveInfo(entry.FullName.Substring(0,3)).DriveType != DriveType.Fixed)
                throw new IOException("⟦RecycleUnavailable⟧");
            if ((keeper==null) != String.IsNullOrEmpty(expectedHash)) throw new IOException("⟦CopiesChanged⟧");
            // Deny writes and deletes on the retained file through the entire operation.
            using (var retained=keeper==null ? null : OpenSnapshot(keeper,roots,false))
            using (var target=OpenSnapshot(entry,roots,!permanent,permanent)) {
                if (retained!=null && (String.Equals(entry.FullName,keeper.FullName,StringComparison.OrdinalIgnoreCase) ||
                    HashStream(retained,0,state)!=expectedHash || !EqualBytes(retained,target,state))) throw new IOException("⟦CopiesChanged⟧");
                if ((bool)state["Cancel"]) throw new OperationCanceledException();
                if (permanent) {
                    // FileDispositionInfo addresses this verified open file, never a later occupant of the path.
                    byte delete=1;
                    if (!SetFileInformationByHandle(target.SafeFileHandle,4,ref delete,1))
                        throw new Win32Exception(Marshal.GetLastWin32Error());
                } else {
                    RecycleBin.Move(entry.FullName);
                }
            }
            if (permanent && (GetFileAttributesW(@"\\?\"+entry.FullName)!=UInt32.MaxValue ||
                Marshal.GetLastWin32Error()!=2)) throw new IOException("⟦RemovalNotVerified⟧");
        }
    }

    // The shell can downgrade a recycle request if a volume is offline or the file is too large.
    // Reject a permanent delete before the shell executes it.
    [ComVisible(true), Guid("04b0f1a7-9490-44bc-96e1-4296a31252e2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IRecycleProgress {
        void StartOperations();
        void FinishOperations(int result);
        void PreRenameItem(uint flags, IntPtr item, IntPtr name);
        void PostRenameItem(uint flags, IntPtr item, IntPtr name, int result, IntPtr created);
        void PreMoveItem(uint flags, IntPtr item, IntPtr destination, IntPtr name);
        void PostMoveItem(uint flags, IntPtr item, IntPtr destination, IntPtr name, int result, IntPtr created);
        void PreCopyItem(uint flags, IntPtr item, IntPtr destination, IntPtr name);
        void PostCopyItem(uint flags, IntPtr item, IntPtr destination, IntPtr name, int result, IntPtr created);
        void PreDeleteItem(uint flags, IntPtr item);
        void PostDeleteItem(uint flags, IntPtr item, int result, IntPtr created);
        void PreNewItem(uint flags, IntPtr destination, IntPtr name);
        void PostNewItem(uint flags, IntPtr destination, IntPtr name, IntPtr template, uint attributes, int result, IntPtr created);
        void UpdateProgress(uint total, uint completed);
        void ResetTimer();
        void PauseTimer();
        void ResumeTimer();
    }

    [ComVisible(true), ClassInterface(ClassInterfaceType.None)]
    public sealed class RecycleProgress : IRecycleProgress {
        public bool Completed { get; private set; }
        public void PreDeleteItem(uint flags, IntPtr item) {
            const uint recycle = 0x80; // TSF_DELETE_RECYCLE_IF_POSSIBLE
            if ((flags & recycle) == 0) throw new COMException("⟦RecycleUnavailable⟧", unchecked((int)0x80004004));
        }
        public void PostDeleteItem(uint flags, IntPtr item, int result, IntPtr created) {
            Completed = result >= 0 && created != IntPtr.Zero;
        }
        public void StartOperations() {}
        public void FinishOperations(int result) {}
        public void PreRenameItem(uint flags, IntPtr item, IntPtr name) {}
        public void PostRenameItem(uint flags, IntPtr item, IntPtr name, int result, IntPtr created) {}
        public void PreMoveItem(uint flags, IntPtr item, IntPtr destination, IntPtr name) {}
        public void PostMoveItem(uint flags, IntPtr item, IntPtr destination, IntPtr name, int result, IntPtr created) {}
        public void PreCopyItem(uint flags, IntPtr item, IntPtr destination, IntPtr name) {}
        public void PostCopyItem(uint flags, IntPtr item, IntPtr destination, IntPtr name, int result, IntPtr created) {}
        public void PreNewItem(uint flags, IntPtr destination, IntPtr name) {}
        public void PostNewItem(uint flags, IntPtr destination, IntPtr name, IntPtr template, uint attributes, int result, IntPtr created) {}
        public void UpdateProgress(uint total, uint completed) {}
        public void ResetTimer() {}
        public void PauseTimer() {}
        public void ResumeTimer() {}
    }

    internal static class RecycleBin {
        // IFileOperation slots precede DeleteItem in the order defined by shobjidl_core.h.
        [ComImport,Guid("947AAB5F-0A5C-4C13-B4D6-4BF7836FC9F8"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        interface IFileOperation {
            void Advise(IntPtr sink,out uint cookie); void Unadvise(uint cookie);
            void SetOperationFlags(uint flags);
            void SetProgressMessage([MarshalAs(UnmanagedType.LPWStr)] string message);
            void SetProgressDialog(IntPtr dialog); void SetProperties(IntPtr properties); void SetOwnerWindow(IntPtr hwnd);
            void ApplyPropertiesToItem(IntPtr item); void ApplyPropertiesToItems(IntPtr items);
            void RenameItem(IntPtr item,IntPtr name,IntPtr sink); void RenameItems(IntPtr items,IntPtr name);
            void MoveItem(IntPtr item,IntPtr dest,IntPtr name,IntPtr sink); void MoveItems(IntPtr items,IntPtr dest);
            void CopyItem(IntPtr item,IntPtr dest,IntPtr name,IntPtr sink); void CopyItems(IntPtr items,IntPtr dest);
            void DeleteItem(IntPtr item,[MarshalAs(UnmanagedType.Interface)] IRecycleProgress sink); void DeleteItems(IntPtr items);
            void NewItem(IntPtr dest,uint attrs,IntPtr name,IntPtr template,IntPtr sink);
            void PerformOperations(); void GetAnyOperationsAborted([MarshalAs(UnmanagedType.Bool)] out bool aborted);
        }
        [DllImport("shell32.dll",CharSet=CharSet.Unicode,PreserveSig=false)]
        static extern void SHCreateItemFromParsingName(string path,IntPtr context,ref Guid iid,out IntPtr item);
        internal static void Move(string path) {
            var operation=(IFileOperation)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("3AD05575-8857-4850-9277-11B85BDB8E09")));
            IntPtr item=IntPtr.Zero;
            try {
                var iid=new Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE");
                SHCreateItemFromParsingName(path,IntPtr.Zero,ref iid,out item);
                // RECYCLEONDELETE | EARLYFAILURE | NOERRORUI | SILENT | NO_CONNECTED_ELEMENTS.
                var guard = new RecycleProgress();
                operation.SetOperationFlags(0x00182444); // includes FOF_ALLOWUNDO
                operation.DeleteItem(item,guard);
                operation.PerformOperations();
                bool aborted; operation.GetAnyOperationsAborted(out aborted);
                if (aborted || !guard.Completed || File.Exists(path)) throw new IOException("⟦RecycleUnavailable⟧");
            } finally {
                if (item!=IntPtr.Zero) Marshal.Release(item);
                Marshal.FinalReleaseComObject(operation);
            }
        }
    }
}
