"use client";

import { useRef, useState, type FormEvent } from "react";
import { useRouter } from "next/navigation";
import type { AdminLesson, LessonEdit } from "@/lib/server/admin-lessons";
import { useHydrated } from "@/lib/use-hydrated";
import { readWatDateTime, writeWatDateTime } from "@/lib/wat";
import styles from "../enquiries/inbox.module.css";
import editor from "./lesson-editor.module.css";

type Material = LessonEdit["materials"][number] & { rowId: number };
type Feedback = { text: string; error?: boolean };
type MutationResult = { lesson: AdminLesson } | { error: string };

const initialFields: LessonEdit = {
  title: "", topic: "", position: 1, startsAt: null, notes: "", materials: [], state: "draft",
  showInPublicSchedule: false, liveDestination: null,
};

const mutationErrors: Record<string, string> = {
  STALE_RECORD: "This lesson changed. Reload it before saving again.",
  PRECONDITION_REQUIRED: "Reload this lesson before saving again.",
  STATE_CONFLICT: "The selected position or action conflicts with the current lessons.",
  INVALID_REPLAY_DESTINATION: "Enter the exact private Telegram post link from the current class group.",
  VALIDATION_FAILED: "Check the lesson fields and the current class-group details.",
  SIGN_IN_REQUIRED: "Sign in and verify founder access before trying again.",
  ACCESS_DENIED: "Verify founder access on the Admin Dashboard before trying again.",
  RATE_LIMITED: "Too many requests. Try again shortly.",
  RESOURCE_UNAVAILABLE: "This lesson or cohort is unavailable.",
};

function field(form: FormData, key: string) {
  return String(form.get(key) ?? "");
}

function LessonFeedback({ feedback }: { feedback: Feedback | null }) {
  if (!feedback) return null;
  return <p role={feedback.error ? "alert" : "status"} className={feedback.error ? styles.error : undefined}>{feedback.text}</p>;
}

export function LessonEditor({ cohortCode, initialLesson, initialEtag }: {
  cohortCode: string;
  initialLesson?: AdminLesson;
  initialEtag?: string;
}) {
  const router = useRouter();
  const ready = useHydrated();
  const [saved, setSaved] = useState(initialLesson);
  const [etag, setEtag] = useState(initialEtag);
  const [busy, setBusy] = useState(false);
  const [lessonFeedback, setLessonFeedback] = useState<Feedback | null>(null);
  const [replayFeedback, setReplayFeedback] = useState<Feedback | null>(null);
  const [confirmation, setConfirmation] = useState(false);
  const [materials, setMaterials] = useState<Material[]>(() =>
    (initialLesson?.lesson.materials ?? []).map((material, rowId) => ({ ...material, rowId })));
  const nextRow = useRef(materials.length);
  const submitting = useRef(false);
  const fields = initialLesson?.lesson ?? initialFields;
  const disabled = !ready || busy;
  const lessonEndpoint = saved ? `/api/v1/admin/lessons/${saved.id}`
    : `/api/v1/admin/cohorts/${encodeURIComponent(cohortCode)}/lessons`;

  async function mutate(url: string, method: "POST" | "PUT" | "DELETE",
    payload?: LessonEdit | { postUrl: string }): Promise<MutationResult | null> {
    if (!ready || submitting.current) return null;
    submitting.current = true;
    setBusy(true);
    try {
      const response = await fetch(url, {
        method,
        headers: { ...(payload ? { "Content-Type": "application/json" } : {}), ...(etag ? { "If-Match": etag } : {}) },
        ...(payload ? { body: JSON.stringify(payload) } : {}),
      });
      if (!response.ok) {
        const issue: { code?: string } = await response.json().catch(() => ({}));
        return { error: mutationErrors[issue.code ?? ""] ?? "This change could not be saved. Try again shortly." };
      }
      const updated = await response.json() as AdminLesson;
      const nextEtag = response.headers.get("ETag");
      if (!nextEtag || typeof updated.id !== "string") {
        return { error: "Reload the lesson to confirm that the change was saved." };
      }
      setSaved(updated);
      setEtag(nextEtag);
      return { lesson: updated };
    } catch {
      return { error: "This change could not be saved. Try again shortly." };
    } finally {
      submitting.current = false;
      setBusy(false);
    }
  }

  function updateMaterial(rowId: number, key: "label" | "url", value: string) {
    setMaterials((current) => current.map((material) => material.rowId === rowId ? { ...material, [key]: value } : material));
  }

  function addMaterial() {
    const rowId = nextRow.current++;
    setMaterials((current) => [...current, { label: "", url: "", rowId }]);
  }

  async function saveLesson(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const form = new FormData(event.currentTarget);
    const localTime = field(form, "startsAt");
    const previous = saved?.lesson.startsAt ?? null;
    const startsAt = localTime === writeWatDateTime(previous) ? previous : readWatDateTime(localTime);
    if (localTime && !startsAt) {
      setLessonFeedback({ text: "Enter a valid class date and time in WAT.", error: true });
      return;
    }
    const groupId = field(form, "liveGroupId").trim();
    const url = field(form, "liveUrl").trim();
    if (Boolean(groupId) !== Boolean(url)) {
      setLessonFeedback({ text: "Enter both the class-group ID and live destination, or leave both empty.", error: true });
      return;
    }

    const payload: LessonEdit = {
      title: field(form, "title").trim(),
      topic: field(form, "topic").trim(),
      position: Number(field(form, "position")),
      startsAt,
      notes: field(form, "notes"),
      materials: materials.filter(({ label, url }) => label.trim() || url.trim())
        .map(({ label, url }) => ({ label: label.trim(), url: url.trim() })),
      state: field(form, "state") as LessonEdit["state"],
      showInPublicSchedule: form.has("showInPublicSchedule"),
      liveDestination: groupId ? { groupId, url } : null,
    };
    const creating = !saved;
    setLessonFeedback(null);
    const result = await mutate(lessonEndpoint, creating ? "POST" : "PUT", payload);
    if (!result) return;
    if ("error" in result) {
      setLessonFeedback({ text: result.error, error: true });
      return;
    }
    if (creating) {
      router.replace(`/admin/lessons/${encodeURIComponent(result.lesson.id)}`);
    } else {
      setLessonFeedback({ text: "Lesson saved." });
      router.refresh();
    }
  }

  async function saveReplay(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setConfirmation(false);
    setReplayFeedback(null);
    const postUrl = field(new FormData(event.currentTarget), "postUrl").trim();
    const result = await mutate(`${lessonEndpoint}/replay`, "PUT", { postUrl });
    if (!result) return;
    setReplayFeedback("error" in result ? { text: result.error, error: true } : { text: "Replay published." });
  }

  async function withdrawReplay() {
    setReplayFeedback(null);
    const result = await mutate(`${lessonEndpoint}/replay`, "DELETE");
    if (!result) return;
    setConfirmation(false);
    setReplayFeedback("error" in result ? { text: result.error, error: true } : { text: "Replay withdrawn." });
  }

  return (
    <>
      <section className={styles.panel} aria-labelledby="lesson-fields-heading">
        <h2 id="lesson-fields-heading">Lesson details</h2>
        <form className={editor.form} onSubmit={saveLesson} aria-busy={busy}>
          <fieldset disabled={disabled} className={editor.fields}>
            <div className={editor.pair}>
              <label>Title<input name="title" defaultValue={fields.title} maxLength={160} required /></label>
              <label>Topic<input name="topic" defaultValue={fields.topic} maxLength={160} required /></label>
            </div>
            <div className={editor.pair}>
              <label>Schedule position<input name="position" type="number" defaultValue={fields.position} min={1} max={2147483647} required /></label>
              <label>Class time (WAT)<input name="startsAt" type="datetime-local" defaultValue={writeWatDateTime(fields.startsAt)} /></label>
            </div>
            <label>Notes<textarea name="notes" defaultValue={fields.notes} maxLength={20000} rows={6} /></label>
            <fieldset className={editor.fields}>
              <legend>Materials</legend>
              {materials.map(({ rowId, label, url }, index) => (
                <div className={editor.material} key={rowId}>
                  <label>Material {index + 1} label<input value={label} maxLength={120}
                    onChange={(event) => updateMaterial(rowId, "label", event.currentTarget.value)} /></label>
                  <label>Material {index + 1} URL<input type="url" value={url} maxLength={2048}
                    onChange={(event) => updateMaterial(rowId, "url", event.currentTarget.value)} /></label>
                  <button type="button" className="button button-outline" aria-label={`Remove material ${index + 1}`}
                    onClick={() => setMaterials((current) => current.filter((material) => material.rowId !== rowId))}>Remove</button>
                </div>
              ))}
              <button type="button" className="button button-outline" onClick={addMaterial} disabled={materials.length >= 30}>Add material</button>
            </fieldset>
            <fieldset className={editor.fields}>
              <legend>Class access</legend>
              <div className={editor.pair}>
                <label>Class-group ID<input name="liveGroupId" defaultValue={fields.liveDestination?.groupId} maxLength={36} /></label>
                <label>Live Telegram link<input name="liveUrl" type="url" defaultValue={fields.liveDestination?.url} maxLength={2048} /></label>
              </div>
            </fieldset>
            <label>Publication state<select name="state" defaultValue={fields.state}>
              <option value="draft">Draft</option>
              <option value="published">Published</option>
              <option value="withdrawn">Withdrawn</option>
            </select></label>
            <label className={editor.checkbox}><input name="showInPublicSchedule" type="checkbox"
              defaultChecked={fields.showInPublicSchedule} /> Show on the public schedule</label>
            <button className="button button-primary" type="submit">{saved ? "Save lesson" : "Create lesson"}</button>
          </fieldset>
          <LessonFeedback feedback={lessonFeedback} />
        </form>
      </section>
      {saved && (
        <section className={styles.panel} aria-labelledby="lesson-replay-heading">
          <h2 id="lesson-replay-heading">Class replay</h2>
          {saved.replay ? (
            <p><a href={saved.replay.postUrl} rel="noreferrer">Current private Telegram post</a></p>
          ) : <p>Replay pending.</p>}
          {saved.lesson.state === "published" ? (
            <form className={editor.form} onSubmit={saveReplay} aria-busy={busy}>
              <fieldset disabled={disabled} key={saved.replay?.postUrl ?? "pending"} className={editor.fields}>
                <label>Private Telegram post URL<input name="postUrl" type="url" defaultValue={saved.replay?.postUrl}
                  placeholder="https://t.me/c/…" maxLength={2048} required /></label>
                <button type="submit" className="button button-primary">{saved.replay ? "Replace replay" : "Publish replay"}</button>
              </fieldset>
            </form>
          ) : <p>Publish the lesson before publishing its replay.</p>}
          {saved.replay && (confirmation ? (
            <>
              <p>Remove the replay for {saved.lesson.title} from the Student Portal?</p>
              <div className={styles.actions}>
                <button type="button" className="button button-outline" disabled={disabled} onClick={withdrawReplay}>Confirm withdrawal</button>
                <button type="button" className="button button-outline" disabled={disabled} onClick={() => setConfirmation(false)}>Cancel</button>
              </div>
            </>
          ) : (
            <div className={styles.actions}>
              <button type="button" className="button button-outline" disabled={disabled}
                onClick={() => setConfirmation(true)}>Withdraw replay</button>
            </div>
          ))}
          <LessonFeedback feedback={replayFeedback} />
        </section>
      )}
    </>
  );
}
