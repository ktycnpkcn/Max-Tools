# -*- coding: utf-8 -*-
# MaxTools <-> RizomUV köprüsü. MaxTools.ms bunu Max'in Python'unda python.import ile çağırır.
# RizomUVLink (RizomUV kurulumundaki açık kaynak modül) ile çalışan Rizom'a komut gönderir:
# send = OBJ'yi Rizom'a yükle (gerekirse Rizom'u başlat), get = Rizom'a aynı OBJ'yi kaydettir.
# Bağlantı nesnesi sys üzerinde saklanır: modül her çağrıda yeniden yüklenebilir (güncelleme), bağ kopmaz.
import sys
import os


def _install_dir(exe):
    if exe and os.path.isfile(exe):
        return os.path.dirname(exe)
    try:
        import winreg
        for i in range(9, 1, -1):
            for j in range(10, -1, -1):
                try:
                    key = winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE,
                                         "SOFTWARE\\Rizom Lab\\RizomUV VS RS 202%d.%d" % (i, j))
                    return os.path.dirname(winreg.QueryValue(key, "rizomuv.exe"))
                except OSError:
                    pass
    except Exception:
        pass
    return None


def _link_class(exe):
    d = _install_dir(exe)
    if d is None:
        raise RuntimeError("RizomUV installation not found")
    lib = os.path.join(d, "RizomUVLink")
    if not os.path.isdir(lib):
        raise RuntimeError("RizomUVLink not found (RizomUV 2022.2 or newer needed)")
    # Python 3.8+ bağımlı DLL'leri (libzmq, libsodium) PATH'te aramaz
    for p in (os.path.join(lib, "win"), d):
        try:
            os.add_dll_directory(p)
        except Exception:
            pass
    if lib not in sys.path:
        sys.path.insert(0, lib)
    from RizomUVLink import CRizomUVLink
    return CRizomUVLink


BUSY = "busy: RizomUV is not answering. Close any open dialog in RizomUV, then try again."


def _alive():
    """Bizim başlattığımız Rizom hâlâ açıksa bağlantıyı döndürür. Yalnızca port bakılır: Rizom'da açık bir
    pencere (uyarı vb.) varken komutlar zaman aşımına düşer ama Rizom yaşıyordur, ikinci bir Rizom açılmamalı."""
    l = getattr(sys, "_mt_rizom_link", None)
    if l is None:
        return None
    try:
        if l.port is not None and l.TCPPortIsOpen(l.port):
            return l
    except Exception:
        pass
    sys._mt_rizom_link = None
    return None


def send(path, exe):
    """OBJ'yi Rizom'a yükler. 'ok' | 'busy: ...' (Rizom açık ama cevap vermiyor) | 'error: ...' (bağlantı kurulamadı)"""
    l = _alive()
    if l is None:
        try:
            cls = _link_class(exe)
            l = cls()
            cwd = os.getcwd()
            try:
                l.RunRizomUV(wait=False)   # çalışma klasörünü değiştiriyor: geri al
            finally:
                os.chdir(cwd)
        except Exception as e:
            return "error: " + str(e)
        sys._mt_rizom_link = l
        # İlk açılış (lisans, eklentiler) 10 sn'yi geçebilir: her deneme en fazla 10 sn bekler
        ready = False
        for i in range(6):
            try:
                l.RizomUVVersion()
                ready = True
                break
            except Exception:
                pass
        if not ready:
            return BUSY
    try:
        l.Load({"File.Path": path, "File.XYZUVW": True, "File.ImportGroups": True, "__Focus": True})
        return "ok"
    except Exception as e:
        return BUSY if "not responding" in str(e) else "busy: " + str(e)


def get(path):
    """Rizom'daki modeli aynı OBJ'ye kaydettirir. 'ok' | 'nolink' | 'busy: ...'"""
    l = _alive()
    if l is None:
        return "nolink"
    try:
        l.Save({"File.Path": path})
        return "ok"
    except Exception as e:
        return BUSY if "not responding" in str(e) else "busy: " + str(e)
