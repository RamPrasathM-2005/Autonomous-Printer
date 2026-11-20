import React from "react";
import {createRoot} from "react-dom/client";
import {Check} from "lucide-react";
import "./OneTimeCode.css";

type Phase = "type" | "check" | "ok" | "no";
type Props = {code: string; phase: Phase};

// Six small cells and a caret. Digits rise into their cells;
// a right code draws the cells together until they fuse into
// one capsule that says so, and a wrong one sends a shiver
// down the row and drains the digits out.
export function OneTimeCode({code, phase}: Props) {
  return <div className="one-time-code" data-phase={phase}>
    {Array.from({length: 6}, (_, i) => <span key={i} className="code-cell"
      style={{"--index": i} as React.CSSProperties} aria-hidden="true">
      {code[i] && <span key={code[i]} className="code-digit">{code[i]}</span>}
    </span>)}
    <i className="code-caret" hidden={phase !== "type" || code.length === 6}
      style={{transform: `translateX(${code.length * 100}%)`}}/>
    <span className="code-ok"><Check size={16}/> Verified</span>
    {/* Six real inputs break paste, autofill, backspace and screen readers.
        One field sits over the row and the cells are drawn underneath it. */}
    <input aria-label="Six-digit release code" inputMode="numeric" type="text"
      autoComplete="one-time-code" spellCheck={false} value={code} readOnly={phase !== "type"}
      onChange={e => document.dispatchEvent(new CustomEvent("otp-edit",
        {detail: e.target.value.replace(/\D/g, "").slice(0,6)}))}/>
  </div>;
}

const host = document.getElementById("otpContainer")!;
const root = createRoot(host);
(window as any).renderStationCode = (code: string, phase: Phase) =>
  root.render(<OneTimeCode code={code} phase={phase}/>);
(window as any).renderStationCode("", "type");
