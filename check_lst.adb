--  Randomised check of LST_Scheduler (seed 1337). Run_Simulation only reports through Put_Line, so the harness
--  redirects the output into a file, parses the "Executing" and "Completed" lines and compares them with an
--  independent least-slack-time simulation (preemptive and non-preemptive, ties keep the running task).
--  Also checked: sporadic tasks failing the acceptance test are rejected, nothing runs before its arrival,
--  every task runs exactly Burst ticks.
with Ada.Text_IO; use Ada.Text_IO;
with Ada.Strings.Fixed;
with Ada.Command_Line;
with Ada.Exceptions;
with LST_Scheduler; use LST_Scheduler;
procedure Check_LST is
   type U64 is mod 2**64;
   Rng_State : U64 := 1337;
   function Rand (N : Positive) return Natural is
   begin
      Rng_State := Rng_State * 6364136223846793005 + 1442695040888963407;
      return Natural ((Rng_State / 2**33) mod U64 (N));
   end Rand;

   Max_T : constant := 6;
   Horizon : constant := 40;
   type Task_Spec is record Id, Arr, Burst, Dl : Natural; Cat : Job_Category; end record;
   type Spec_Array is array (Positive range <>) of Task_Spec;
   Bad_Trace, Bad_Done, Runs, Exceptions, Zero_Burst_Fail : Natural := 0;

   Temp : constant String := "/tmp/lst_trace.txt";

   function Trace_Of (Specs : Spec_Array; Mode : Scheduling_Mode)
      return String is
      F : File_Type;
      S : Scheduler (Max_T);
      Result : String (1 .. 2000);
      Len : Natural := 0;
      procedure Add (T : String) is begin Result (Len + 1 .. Len + T'Length) := T; Len := Len + T'Length; end Add;
   begin
      Create (F, Out_File, Temp);
      Set_Output (F);
      S.Init;
      for T of Specs loop S.Add_Task (Task_ID (T.Id), T.Cat, T.Arr, T.Burst, T.Dl); end loop;
      S.Run_Simulation (Mode, Horizon);
      Set_Output (Standard_Output);
      Close (F);
      Open (F, In_File, Temp);
      while not End_Of_File (F) loop
         declare
            L : constant String := Get_Line (F);
            P : constant Natural := Ada.Strings.Fixed.Index (L, " : Executing Task");
            Q : constant Natural := Ada.Strings.Fixed.Index (L, " Completed!");
            I : Natural;
         begin
            if P > 0 then
               declare
                  T : constant Natural := Natural'Value (L (L'First + 5 .. P - 1));
                  B : constant Natural := Ada.Strings.Fixed.Index (L, " |");
                  K : constant Natural := Natural'Value (L (P + 17 .. B - 1));
               begin
                  Add ("E" & Natural'Image (T) & ":" & Natural'Image (K) & ";");
               end;
            elsif Q > 0 then
               I := Ada.Strings.Fixed.Index (L, " : Task");
               Add ("C" & L (L'First + 4 .. I - 1) & ":" & L (I + 7 .. Q - 1) & ";");
            end if;
         end;
      end loop;
      Close (F);
      return Result (1 .. Len);
   exception
      when others =>
         Set_Output (Standard_Output);
         if Is_Open (F) then Close (F); end if;
         raise;
   end Trace_Of;

   function Expected (Specs : Spec_Array; Mode : Scheduling_Mode) return String is
      Rem_T : array (Specs'Range) of Integer;
      Done  : array (Specs'Range) of Boolean := [others => False];
      Accepted : array (Specs'Range) of Boolean;
      Result : String (1 .. 2000);
      Len : Natural := 0;
      Running : Natural := 0;     --  index of the task executed in the previous tick (0 = none)
      procedure Add (T : String) is begin Result (Len + 1 .. Len + T'Length) := T; Len := Len + T'Length; end Add;
   begin
      for I in Specs'Range loop
         Accepted (I) := Specs (I).Cat = Periodic or else Specs (I).Dl >= Specs (I).Arr + Specs (I).Burst;
         Rem_T (I) := Specs (I).Burst;
      end loop;
      for T in 0 .. Horizon - 1 loop
         declare
            All_Done : Boolean := True;
            Pick : Natural := 0;
            Best : Integer := Integer'Last;
         begin
            for I in Specs'Range loop if Accepted (I) and then not Done (I) then All_Done := False; end if; end loop;
            exit when All_Done;
            if Mode = Non_Preemptive and then Running /= 0 and then not Done (Running) then
               Pick := Running;
            else
               for I in Specs'Range loop
                  if Accepted (I) and then not Done (I) and then Specs (I).Arr <= T then
                     declare Slack : constant Integer := Specs (I).Dl - T - Rem_T (I); begin
                        if Slack < Best then Best := Slack; Pick := I;
                        elsif Slack = Best and then I = Running and then Mode = Preemptive then Pick := I;
                        end if;
                     end;
                  end if;
               end loop;
            end if;
            if Pick /= 0 then
               Add ("E" & Natural'Image (T) & ":" & Natural'Image (Specs (Pick).Id) & ";");
               Rem_T (Pick) := Rem_T (Pick) - 1;
               if Rem_T (Pick) = 0 then
                  Done (Pick) := True;
                  Add ("C" & Natural'Image (T + 1) & ":" & Natural'Image (Specs (Pick).Id) & ";");
                  Running := (if Mode = Non_Preemptive then 0 else Pick);
               else
                  Running := Pick;
               end if;
            else
               Running := 0;
            end if;
         end;
      end loop;
      return Result (1 .. Len);
   end Expected;

   procedure One_Run is
      N : constant Positive := 1 + Rand (Max_T);
      Specs : Spec_Array (1 .. N);
   begin
      for I in Specs'Range loop
         Specs (I).Id := I;
         Specs (I).Arr := Rand (10);
         Specs (I).Burst := 1 + Rand (5);
         Specs (I).Dl := Natural'Max (0, Specs (I).Arr + Specs (I).Burst + Rand (8) - (if Rand (4) = 0 then 2 else 0));
         Specs (I).Cat := (if Rand (2) = 0 then Periodic else Sporadic);
      end loop;
      for M in Scheduling_Mode loop
         declare
            Got : constant String := Trace_Of (Specs, M);
            Want : constant String := Expected (Specs, M);
         begin
            if Got /= Want then Bad_Trace := Bad_Trace + 1; end if;
         end;
      end loop;
   exception when E : others => Set_Output (Standard_Output); Exceptions := Exceptions + 1; if Exceptions < 4 then Put_Line (Ada.Exceptions.Exception_Information (E)); end if;
   end One_Run;
begin
   --  edge case: a job with Burst = 0 must not break the simulation (it has nothing to run)
   for M in Scheduling_Mode loop
      declare
         Specs : constant Spec_Array :=
           [(Id => 1, Arr => 0, Burst => 0, Dl => 5, Cat => Periodic),
            (Id => 2, Arr => 1, Burst => 2, Dl => 6, Cat => Periodic)];
      begin
         declare
            Got : constant String := Trace_Of (Specs, M);
         begin
            if Got /= "E 1: 2;E 2: 2;C 3: 2;" then Zero_Burst_Fail := Zero_Burst_Fail + 1; end if;
         end;
      exception when others =>
         Set_Output (Standard_Output);
         Zero_Burst_Fail := Zero_Burst_Fail + 1;
      end;
   end loop;
   for I in 1 .. 1500 loop Runs := Runs + 1; One_Run; end loop;
   Put_Line ("runs" & Natural'Image (Runs) & " x 2 modes");
   Put_Line ("execution traces differing from the reference LST: " & Natural'Image (Bad_Trace));
   Put_Line ("runs ended by an exception:                        " & Natural'Image (Exceptions));
   Put_Line ("zero-burst job breaks the simulation (2 modes):     " & Natural'Image (Zero_Burst_Fail));
   if Bad_Trace + Exceptions + Zero_Burst_Fail > 0 then Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure); end if;
end Check_LST;
