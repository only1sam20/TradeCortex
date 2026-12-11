const phases = [
  {
    duration: "3 months",
    title: "Teaching",
    description: "Technical, fundamental and sentiment analysis for beginners.",
  },
  {
    duration: "3 months",
    title: "Guidance",
    description: "Monitored practice, guidance and tutor feedback.",
  },
  {
    duration: "Lifetime",
    title: "Community",
    description: "Access to the general mentees’ group for eligible learners.",
  },
];

export function ProgrammePhases() {
  return (
    <ul className="phases">
      {phases.map(({ duration, title, description }) => (
        <li className="phase" key={title}>
          <p className="phase-duration">{duration}</p>
          <h3>{title}</h3>
          <p>{description}</p>
        </li>
      ))}
    </ul>
  );
}
