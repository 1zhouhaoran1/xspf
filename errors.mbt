///|
/// Input positions use one-based XML line and column numbers. URI errors
/// outside the XML refer to the caller's document or directory arguments.
#derive(Eq)
pub(all) suberror XspfError {
  InvalidPlaylist(line~ : Int32, column~ : Int32, reason~ : String)
  InvalidUri(String)
  InvalidMapping(String)
  NoMatches
  PlanMismatch
  VerificationFailed
}

///|
pub impl Show for XspfError with fn output(self, logger) {
  match self {
    InvalidPlaylist(line~, column~, reason~) =>
      logger.write_string("line \{line}, column \{column}: \{reason}")
    InvalidUri(reason) | InvalidMapping(reason) => logger.write_string(reason)
    NoMatches => logger.write_string("no matching media locations")
    PlanMismatch =>
      logger.write_string("the current moves differ from the reviewed plan")
    VerificationFailed =>
      logger.write_string("could not verify the rewritten playlist")
  }
}

///|
pub extend XspfError with Show::{to_string}

///|
fn invalid(pos : @xml.SourcePosition, reason : String) -> XspfError {
  InvalidPlaylist(line=pos.line, column=pos.column, reason~)
}
