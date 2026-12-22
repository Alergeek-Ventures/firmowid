//! Runs one script of the in-app assistant and exits.
//!
//! Firmowid starts this program for each script (`Firmowid.Assistant.Script`) and talks to it in
//! JSON messages, each after its length in four big-endian bytes (Erlang's `{:packet, 4}`):
//!
//! 1. in: `{"source", "operations", "limits"}`, once.
//! 2. out: `{"call", "operation", "arguments"}` for each operation the script calls, and
//!    in: `{"call", "ok"}` or `{"call", "error"}` with its answer, in any order.
//! 3. out: `{"result", "logs"}` or `{"error", "logs"}`, last.
//!
//! The script reaches nothing but those operations. This is a process of its own, not a NIF, so a
//! script the engine cannot interrupt (a regular expression that backtracks forever) can be
//! ended: when Firmowid closes the port, standard input ends and the reading thread exits.

use std::collections::HashMap;
use std::io::{self, Read, Write};
use std::sync::{Arc, Mutex, PoisonError};

use futures_channel::oneshot;
use psychoscript::{
    DiagnosticKind, Failure, HostError, HostFunction, HostString, HostValue, Limits, Namespace,
    Resolved, Runtime,
};
use serde::Deserialize;
use serde_json::{Value, json};

type Answer = Result<Value, String>;

/// The calls waiting for their answers, by number, and the number of the next one.
#[derive(Default)]
struct Calls {
    next: u64,
    waiting: HashMap<u64, oneshot::Sender<Answer>>,
}

#[derive(Deserialize)]
struct Start {
    source: String,
    operations: Vec<String>,
    limits: StartLimits,
}

#[derive(Deserialize)]
struct StartLimits {
    timeout_ms: u64,
    heap_bytes: u64,
    process_bytes: u64,
    steps: u64,
    result_bytes: usize,
    log_bytes: usize,
}

#[derive(Deserialize)]
struct Reply {
    call: u64,
    #[serde(default)]
    ok: Value,
    error: Option<String>,
}

fn main() -> io::Result<()> {
    let start: Start = serde_json::from_slice(&read_message()?)?;
    limit_process(start.limits.process_bytes)?;

    let calls = Arc::new(Mutex::new(Calls::default()));
    let answered = Arc::clone(&calls);
    std::thread::spawn(move || {
        let _ = deliver_answers(&answered);
        std::process::exit(0);
    });

    write_message(&run(start, calls))
}

fn run(start: Start, calls: Arc<Mutex<Calls>>) -> Value {
    let operations: Arc<[String]> = start.operations.into();
    let result_bytes = start.limits.result_bytes;

    let outcome = Runtime::make()
        .globals(move |_run| {
            [(
                "tools",
                HostValue::Namespace(operations_namespace(&operations, &calls)),
            )]
        })
        .limits(Limits {
            timeout_ms: Some(start.limits.timeout_ms),
            max_heap_bytes: Some(start.limits.heap_bytes),
            max_steps: Some(start.limits.steps),
            max_result_bytes: Some(result_bytes),
            max_output_bytes: Some(start.limits.log_bytes),
            ..Default::default()
        })
        .execute(start.source.as_str());

    let logs = outcome.log_lines();

    match outcome.json() {
        Ok(result) => json!({"result": result, "logs": logs}),
        Err(diagnostic) => json!({
            "error": {
                "message": match diagnostic.kind {
                    DiagnosticKind::ResultLimitExceeded => format!(
                        "The result is over {result_bytes} bytes. Return aggregates or fewer records and fields."
                    ),
                    _ => diagnostic.message_lossy(),
                },
                "line": diagnostic.location.map(|(line, _column)| line),
                "suggestions": diagnostic.suggestions_lossy(),
            },
            "logs": logs,
        }),
    }
}

fn operations_namespace(operations: &Arc<[String]>, calls: &Arc<Mutex<Calls>>) -> Namespace {
    let (listed, operations, calls) = (
        Arc::clone(operations),
        Arc::clone(operations),
        Arc::clone(calls),
    );

    Namespace::new(
        move |path| {
            Ok(match path {
                [] => listed.iter().map(HostString::from).collect(),
                _ => Vec::new(),
            })
        },
        move |path| {
            let name = path
                .iter()
                .map(HostString::to_string_lossy)
                .collect::<Vec<_>>()
                .join(".");

            if operations.contains(&name) {
                Resolved::Function(operation(name, Arc::clone(&calls)))
            } else {
                Resolved::Missing(Failure::missing(format!(
                    "There is no operation `{name}`. describe_operations lists the available ones."
                )))
            }
        },
    )
}

fn operation(name: String, calls: Arc<Mutex<Calls>>) -> HostFunction {
    HostFunction::new_async(move |arguments, _call| {
        let arguments = arguments
            .first()
            .map_or(Some(json!({})), HostValue::to_json);
        let answer = arguments
            .ok_or_else(|| "Pass the arguments as one object of plain data.".to_owned())
            .and_then(|arguments| ask(&name, &arguments, &calls).map_err(|e| e.to_string()));

        async move {
            let answer = match answer {
                Ok(answer) => answer.await.unwrap_or_else(|e| Err(e.to_string())),
                Err(message) => Err(message),
            };

            answer
                .map(|value| HostValue::from_json(&value))
                .map_err(|message| HostError::located("Error", message))
        }
    })
}

fn ask(
    operation: &str,
    arguments: &Value,
    calls: &Mutex<Calls>,
) -> io::Result<oneshot::Receiver<Answer>> {
    let (sender, receiver) = oneshot::channel();

    let call = {
        let mut calls = calls.lock().unwrap_or_else(PoisonError::into_inner);
        let call = calls.next;
        calls.next += 1;
        calls.waiting.insert(call, sender);
        call
    };

    write_message(&json!({"call": call, "operation": operation, "arguments": arguments}))?;
    Ok(receiver)
}

/// Hands each answer to its call until standard input ends.
fn deliver_answers(calls: &Mutex<Calls>) -> io::Result<()> {
    loop {
        let reply: Reply = serde_json::from_slice(&read_message()?)?;
        let sender = calls
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .waiting
            .remove(&reply.call);

        if let Some(sender) = sender {
            let _ = sender.send(reply.error.map_or(Ok(reply.ok), Err));
        }
    }
}

/// Bounds the memory of the whole process: the engine's own limit leaves out what a built-in
/// allocates while it runs, such as a regular expression's backtracking.
fn limit_process(bytes: u64) -> io::Result<()> {
    let limit = libc::rlimit {
        rlim_cur: bytes as libc::rlim_t,
        rlim_max: bytes as libc::rlim_t,
    };

    // SAFETY: `setrlimit` only reads the struct, which outlives the call.
    match unsafe { libc::setrlimit(libc::RLIMIT_AS, &limit) } {
        0 => Ok(()),
        _ => Err(io::Error::last_os_error()),
    }
}

fn read_message() -> io::Result<Vec<u8>> {
    let mut input = io::stdin().lock();
    let mut length = [0; 4];
    input.read_exact(&mut length)?;

    let mut message = vec![0; u32::from_be_bytes(length) as usize];
    input.read_exact(&mut message)?;
    Ok(message)
}

fn write_message(message: &Value) -> io::Result<()> {
    let message = serde_json::to_vec(message)?;
    let length = u32::try_from(message.len()).map_err(io::Error::other)?;

    let mut output = io::stdout().lock();
    output.write_all(&length.to_be_bytes())?;
    output.write_all(&message)?;
    output.flush()
}
