import { useEffect, useState } from "react";
import { api } from "../api";

type Share = {
  active: boolean; tid?: string; url?: string; pair_url?: string | null; qr_svg?: string; code_expires_in?: number;
  phones?: number; stopped?: string | null;
};

/** Review this cut on a phone: the desktop shares it on the home Wi-Fi and shows a QR code to scan. */
export default function PhoneShare({ pid, tid, onClose }: { pid: string; tid: string; onClose: () => void }) {
  const [s, setS] = useState<Share | null>(null);
  const [err, setErr] = useState("");

  useEffect(() => {
    api<Share>(`/projects/${pid}/timelines/${tid}/share`, { body: {} }).then(setS).catch((e) => setErr(e.message));
  }, [pid, tid]);
  useEffect(() => {
    if (!s?.active) return;
    const id = setInterval(() => api<Share>("/share").then(setS).catch(() => {}), 3000);
    return () => clearInterval(id);
  }, [s?.active]);

  const stop = async () => {
    await api("/share", { method: "DELETE" }).catch(() => {});
    onClose();
  };
  const another = () => api<Share>("/share/code", { body: {} }).then(setS).catch((e) => setErr(e.message));

  return (
    <div className="modal-bg" role="dialog" aria-modal="true" aria-label="Review on your phone" onClick={onClose}>
      <div className="modal card" style={{ width: "min(460px, 100%)" }} onClick={(e) => e.stopPropagation()}>
        <h2 style={{ marginTop: 0 }}>Review on your phone</h2>
        {err && <p className="err">{err}</p>}
        {!s && !err && <p className="dim">Starting…</p>}
        {s?.active && (
          <>
            <p className="dim">
              Scan this with your phone's camera. Your phone must be on the same Wi-Fi as this computer. It can watch this
              cut and turn decisions on and off, nothing else.
            </p>
            {s.pair_url && s.qr_svg ? (
              <>
                <div style={{ display: "grid", placeItems: "center", margin: "12px 0" }} aria-label="QR code"
                  dangerouslySetInnerHTML={{ __html: s.qr_svg }} />
                <p className="small dim" style={{ wordBreak: "break-all" }}>Or open: {s.pair_url}</p>
                <p className="small dim">The code works once and runs out in {Math.ceil((s.code_expires_in ?? 0) / 60)} min.</p>
              </>
            ) : (
              <p className="dim">The code was used{s.phones ? "" : " or ran out"}. Show a new one for another phone.</p>
            )}
            <p><b>{s.phones ?? 0}</b> phone{s.phones === 1 ? "" : "s"} connected.</p>
            <p className="small dim">
              Anyone on this Wi-Fi could see the traffic, so share on a network you trust. Sharing stops when you stop it,
              when you quit PrePro, or after 30 minutes without use.
            </p>
            <div className="row" style={{ justifyContent: "flex-end", gap: 8 }}>
              {!s.pair_url && <button className="btn small" onClick={another}>New code</button>}
              <button className="btn small" onClick={onClose}>Keep sharing</button>
              <button className="btn small primary" onClick={stop}>Stop sharing</button>
            </div>
          </>
        )}
        {s && !s.active && (
          <>
            <p className="dim">Sharing stopped{s.stopped ? ` (${s.stopped})` : ""}.</p>
            <div className="row" style={{ justifyContent: "flex-end" }}><button className="btn small" onClick={onClose}>Close</button></div>
          </>
        )}
        {err && <div className="row" style={{ justifyContent: "flex-end" }}><button className="btn small" onClick={onClose}>Close</button></div>}
      </div>
    </div>
  );
}
