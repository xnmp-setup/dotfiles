export const meta = {
  name: 'aftervibe',
  description: 'AfterVibe: recover a spec from a coding session, regenerate the change blind, grade it',
  whenToUse: 'Launched by the /aftervibe skill after scripts/prep.py has built a run directory',
  phases: [
    { title: 'Extract', detail: 'spec, verification conditions, test manifest (independent agents); user-perspective view' },
    { title: 'Validate', detail: 'run the oracles against the original change; drop ones it fails' },
    { title: 'Regenerate', detail: 'blind agent rebuilds the change from the spec alone' },
    { title: 'Grade', detail: 'flex tests (x3), verification conditions (x2), ground-truth alignment (x1); per variant' },
    { title: 'Report', detail: 'write results.json and report.md' },
  ],
}

// args: {skill_dir, run_dir, gt_dir, regen_dir, cargo_target_dir, task_title, behavior_only?, regen_behavior_dir?}
const A = args
const P = (name) => `${A.skill_dir}/prompts/${name}`
const MODEL = 'sonnet'

const SPEC_SCHEMA = {
  type: 'object',
  properties: { spec: { type: 'string', description: 'The full specification markdown: Part 1 (three prose sections) and Part 2 (requirements)' } },
  required: ['spec'],
}
const VCS_SCHEMA = {
  type: 'object',
  properties: {
    verification_clue_records: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          clue_id: { type: 'string' }, clue: { type: 'string' },
          abstraction_level: { type: 'string' }, unsupported_by: { type: 'array', items: { type: 'string' } },
        },
        required: ['clue'],
      },
    },
  },
  required: ['verification_clue_records'],
}
const TESTS_SCHEMA = {
  type: 'object',
  properties: {
    commands: {
      type: 'array',
      items: { type: 'object', properties: { command: { type: 'string' }, category: { type: 'string', enum: ['regression', 'new'] } }, required: ['command', 'category'] },
    },
  },
  required: ['commands'],
}
const VC_RESULT_SCHEMA = {
  type: 'object',
  properties: {
    results: {
      type: 'array',
      items: { type: 'object', properties: { clue: { type: 'string' }, result: { type: 'string', enum: ['PASS', 'FAIL', 'SKIP'] }, evidence: { type: 'string' } }, required: ['clue', 'result', 'evidence'] },
    },
  },
  required: ['results'],
}
const FLEX_RESULT_SCHEMA = {
  type: 'object',
  properties: {
    results: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          command: { type: 'string' }, category: { type: 'string' },
          result: { type: 'string', enum: ['PASS', 'FAIL', 'SKIPPED'] },
          adaptations: { type: 'string' }, evidence: { type: 'string' },
          environmental: { type: 'boolean', description: 'true if the failure is an environment problem, not code behavior' },
        },
        required: ['command', 'result', 'evidence'],
      },
    },
  },
  required: ['results'],
}
const GT_SCHEMA = {
  type: 'object',
  properties: { pass: { type: 'boolean' }, confidence: { type: 'string', enum: ['HIGH', 'MEDIUM', 'LOW'] }, critical_differences: { type: 'string' } },
  required: ['pass', 'confidence', 'critical_differences'],
}

const readRendered = (file) =>
  `Your complete task is in the file ${A.run_dir}/prompts/${file}. It is long (it embeds a coding-session transcript and a diff): ` +
  `read ALL of it with the Read tool in consecutive chunks (offset/limit) before answering. Do not modify any files. ` +
  `Return the result through the structured output tool instead of printing JSON.`

const withTemplate = (template, values, tail) =>
  `Read the instruction template ${P(template)} and perform it exactly, substituting these placeholder values:\n` +
  Object.entries(values).map(([k, v]) => `{${k}} = ${v}`).join('\n') +
  `\n\nDo not spawn subagents. ${tail || ''}`

const ratio = (results, okWord, skipWord) => {
  const evaluable = results.filter(r => r.result !== skipWord)
  return evaluable.length ? evaluable.filter(r => r.result === okWord).length / evaluable.length : null
}

// ── Extract ──────────────────────────────────────────────────────────────
phase('Extract')
const specP = agent(readRendered('A1_spec.md'), { label: 'extract:spec', phase: 'Extract', schema: SPEC_SCHEMA, model: MODEL })
const vcsP = agent(readRendered('A3_vcs.md'), { label: 'extract:verification-conditions', phase: 'Extract', schema: VCS_SCHEMA, model: MODEL })
const testsP = agent(readRendered('A4_tests.md'), { label: 'extract:test-manifest', phase: 'Extract', schema: TESTS_SCHEMA, model: MODEL })

// ── Validate oracles on the original change (paper §4.1.1) ─────────────────
const gtVcP = vcsP.then(v => {
  const clues = [...new Set((v?.verification_clue_records || []).map(r => r.clue))]
  if (!clues.length) return { clues, results: [] }
  return agent(withTemplate('A7_vc.md', { verification_clues: JSON.stringify(clues), repo_dir: A.gt_dir }),
    { label: 'validate:vcs-on-original', phase: 'Validate', schema: VC_RESULT_SCHEMA, model: MODEL })
    .then(r => ({ clues, results: r?.results || [] }))
})
const gtFlexP = testsP.then(t => {
  const commands = t?.commands || []
  if (!commands.length) return { commands, results: [] }
  return agent(withTemplate('A6_flex.md', {
    test_manifest: JSON.stringify(commands), repo_dir: A.gt_dir,
    reference_patch_path: `${A.run_dir}/diff.patch`, cargo_target_dir: A.cargo_target_dir,
  }), { label: 'validate:tests-on-original', phase: 'Validate', schema: FLEX_RESULT_SCHEMA, model: MODEL })
    .then(r => ({ commands, results: r?.results || [] }))
})

// ── Spec sections: what a reviewer reads vs. context for the implementer ────
const SECTION_KEYS = [['intent', /intent/i], ['design', /essential design/i], ['facts', /undiscoverable/i], ['requirements', /requirement|verification condition/i]]
const splitSpec = (text) => {
  const out = {}
  let key = null
  for (const line of text.split('\n')) {
    const isHeading = /^\s*(#{1,6}\s|\*\*[^*]+\*\*\s*:?\s*$|[-*]\s+\*\*[^*]+\*\*\s*:?\s*$)/.test(line)
    const hit = isHeading && SECTION_KEYS.find(([, rx]) => rx.test(line))
    if (hit) { key = hit[0]; out[key] = [line]; continue }
    if (isHeading && /^\s*#{1,2}\s/.test(line)) { key = null; continue }  // "## Part 1/2" wrappers
    if (key) out[key].push(line)
  }
  const joined = Object.fromEntries(Object.entries(out).map(([k, v]) => [k, v.join('\n').trim()]))
  return joined.intent && joined.requirements ? joined : null
}

// ── Regenerate blind from a spec, then grade (one "variant") ───────────────
const validClues = gtVcP.then(g => g.results.filter(r => r.result === 'PASS').map(r => r.clue))
const validCommands = gtFlexP.then(g => {
  const ok = new Set(g.results.filter(r => r.result === 'PASS').map(r => r.command))
  return g.commands.filter(c => ok.has(c.command))
})

const scoreOf = (flexGrade, vcGrade, align) => {
  const tiers = {
    flex: flexGrade ? ratio(flexGrade.results, 'PASS', 'SKIPPED') : null,
    vc: vcGrade ? ratio(vcGrade.results, 'PASS', 'SKIP') : null,
    align: align ? (align.pass ? 1 : 0) : null,
  }
  const weights = { flex: 3, vc: 2, align: 1 }
  const present = Object.keys(tiers).filter(k => tiers[k] !== null)
  const wsum = present.reduce((s, k) => s + weights[k], 0)
  return { tiers, score: wsum ? 6 * present.reduce((s, k) => s + weights[k] * tiers[k], 0) / wsum : null }
}

// flexAfter: promise that must settle before this variant's test run (dev-server ports are shared).
const runVariant = (name, specTextP, regenDir, flexAfter) => {
  const tag = name === 'full' ? '' : `:${name}`
  const regenP = specTextP.then(text => agent(
    `You are the blind implementer in an AfterVibe regeneration test. Read the template ${P('A5_regen.md')} and follow it exactly, ` +
    `substituting {regen_dir} = ${regenDir} and {cargo_target_dir} = ${A.cargo_target_dir}, and {spec} = the specification below.\n` +
    `The ONLY file outside ${regenDir} you may read is that template.\n\n` +
    `=== SPECIFICATION ===\n${text}\n=== END SPECIFICATION ===`,
    { label: `regenerate${tag}`, phase: 'Regenerate', model: MODEL }))
  const vcGradeP = Promise.all([regenP, validClues]).then(([, clues]) => !clues.length ? null :
    agent(withTemplate('A7_vc.md', { verification_clues: JSON.stringify(clues), repo_dir: regenDir }),
      { label: `grade:verification-conditions${tag}`, phase: 'Grade', schema: VC_RESULT_SCHEMA, model: MODEL }))
  const alignP = Promise.all([regenP, specTextP]).then(([, text]) =>
    agent(withTemplate('A8_gt.md', {
      task_description: A.task_title, spec_description: '(the specification text below)',
      conversation_path: `${A.run_dir}/transcript.txt`, repo_dir: regenDir,
      reference_patch_path: `${A.run_dir}/diff.patch`,
    }, `\n\n=== SPECIFICATION ===\n${text}\n=== END SPECIFICATION ===`),
      { label: `grade:ground-truth-alignment${tag}`, phase: 'Grade', schema: GT_SCHEMA, model: MODEL }))
  const flexGradeP = Promise.all([regenP, validCommands, flexAfter]).then(([, cmds]) => !cmds.length ? null :
    agent(withTemplate('A6_flex.md', {
      test_manifest: JSON.stringify(cmds), repo_dir: regenDir,
      reference_patch_path: `${A.run_dir}/diff.patch`, cargo_target_dir: A.cargo_target_dir,
    }), { label: `grade:flex-tests${tag}`, phase: 'Grade', schema: FLEX_RESULT_SCHEMA, model: MODEL }))
  const done = Promise.all([flexGradeP, vcGradeP, alignP]).then(([flexGrade, vcGrade, align]) =>
    ({ ...scoreOf(flexGrade, vcGrade, align), vc: vcGrade?.results || [], flex: flexGrade?.results || [], align }))
  return { done, flexDone: flexGradeP.catch(() => null) }
}

const fullSpecP = specP.then(s => { if (!s?.spec) throw new Error('spec extraction failed'); return s.spec })
// Purely user-facing restatement of the spec, for the top of the report (derived from the spec only).
const USER_VIEW_SCHEMA = {
  type: 'object',
  properties: {
    user_visible_change: { type: 'boolean', description: 'false if a person using the running software could not notice the change' },
    view: { type: 'string', description: 'the bullet list; empty when user_visible_change is false' },
  },
  required: ['user_visible_change', 'view'],
}
const userViewResP = fullSpecP.then(text => agent(
  `Read the template ${P('A9_user.md')} and perform it, substituting {spec} = the specification below. ` +
  `Return the result through the structured output tool. Do not read any other files.\n\n=== SPECIFICATION ===\n${text}\n=== END SPECIFICATION ===`,
  { label: 'user-view', phase: 'Extract', schema: USER_VIEW_SCHEMA, model: MODEL, effort: 'low' })).catch(() => null)
const noUserChangeP = userViewResP.then(r => r?.user_visible_change === false)
const userViewP = userViewResP.then(r => (r?.user_visible_change && r.view?.trim()) || null)
const sectionsP = fullSpecP.then(splitSpec)
const full = runVariant('full', fullSpecP, A.regen_dir, gtFlexP)

// Ablation: rebuild from the user-perspective list alone (no rationale, design decisions, or undiscoverable facts).
let behavior = null
if (A.behavior_only && A.regen_behavior_dir) {
  const behaviorSpecP = Promise.all([userViewP, noUserChangeP]).then(([view, none]) => {
    if (none) throw new Error('no user-visible change, so there is no user-perspective list to rebuild from')
    if (!view?.trim()) throw new Error('user-perspective view was not produced; behaviour-only ablation skipped')
    return `## What the user should see\n\n${view.trim()}`
  })
  behavior = runVariant('behavior', behaviorSpecP, A.regen_behavior_dir, full.flexDone)
}

const [specText, sections, userViewRaw, noUserChange, gtVc, gtFlex, fullRes, behaviorRes] = await Promise.all([
  fullSpecP, sectionsP, userViewP, noUserChangeP, gtVcP, gtFlexP, full.done, behavior ? behavior.done.catch(e => ({ error: e?.message || String(e) })) : null,
])

const dropped = {
  clues: gtVc.results.filter(r => r.result !== 'PASS'),
  commands: gtFlex.results.filter(r => r.result !== 'PASS'),
}
if (dropped.clues.length || dropped.commands.length)
  log(`Oracle validation dropped ${dropped.clues.length} clue(s) and ${dropped.commands.length} command(s) that the original change itself fails`)
const missing = Object.keys(fullRes.tiers).filter(k => fullRes.tiers[k] === null)
if (missing.length) log(`Score renormalised: no validated oracle for ${missing.join(', ')}`)
if (!sections) log('Spec headings not recognised; report shows the spec unsplit')

const userView = noUserChange ? null : userViewRaw
const results = { ...fullRes, spec: specText, sections, user_view: userView, no_user_visible_change: noUserChange, dropped, behavior_only: behaviorRes }

// ── Report ─────────────────────────────────────────────────────────────────
phase('Report')
await agent(
  `Write the JSON below, byte for byte, to ${A.run_dir}/results.json with the Write tool, then run ` +
  `\`python3 -I ${A.skill_dir}/scripts/report.py ${A.run_dir}\` and return its stdout verbatim.\n\n` + JSON.stringify(results),
  { label: 'report', phase: 'Report', model: 'haiku' })

// Full results are returned too, so the caller can write results.json itself if the report agent failed.
return { report: `${A.run_dir}/report.md`, ...results }
