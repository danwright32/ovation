"""Whether a job GitHub calls cancelled was stopped by its own time limit."""
import ask_github

SAID = "The job has exceeded the maximum execution time"


def stopped_at_its_limit(repo, job_id):
    notes = ask_github.every("repos/%s/check-runs/%d/annotations" % (repo, job_id), key="message")
    return any(str(note.get("message", "")).startswith(SAID) for note in notes)
