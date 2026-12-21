import type { PublicProgrammePhase } from "@/lib/server/public-programme";

const phases = [
  {
    id: "teaching",
    duration: "3 months",
    title: "Teaching",
    description: "Technical, fundamental and sentiment analysis for beginners.",
  },
  {
    id: "guidance",
    duration: "3 months",
    title: "Guidance",
    description: "Monitored practice, guidance and tutor feedback.",
  },
  {
    id: "community",
    duration: "Lifetime",
    title: "Community",
    description: "Access to the general mentees’ group for eligible learners.",
  },
] as const;

const dateFormat = new Intl.DateTimeFormat("en-GB", { dateStyle: "medium", timeZone: "UTC" });

function PhaseDate({ value }: { value?: string | null }) {
  return value ? <time dateTime={value}>{dateFormat.format(new Date(value))}</time> : <>Pending</>;
}

export function ProgrammePhases({ phaseDates }: { phaseDates?: readonly PublicProgrammePhase[] }) {
  return (
    <ul className="phases">
      {phases.map(({ id, duration, title, description }) => {
        const phase = phaseDates?.find(({ phase }) => phase === id);
        return (
          <li className="phase" key={id}>
            <p className="phase-duration">{phase ? `${phase.plannedMonths} months` : duration}</p>
            <h3>{title}</h3>
            <p>{description}</p>
            {phaseDates && id !== "community" && (
              <dl className="phase-dates">
                <div><dt>Starts</dt><dd><PhaseDate value={phase?.startsOn} /></dd></div>
                <div><dt>Ends</dt><dd><PhaseDate value={phase?.endsOn} /></dd></div>
              </dl>
            )}
          </li>
        );
      })}
    </ul>
  );
}
