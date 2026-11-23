
-----------------------------------------------------
------- Copyright (c) Theodoulos Liontakis  2015 ----
-----------------------------------------------------
--// This source file is free software: you can redistribute it and/or modify
--// it under the terms of the GNU General Public License as published
--// by the Free Software Foundation, either version 3 of the License, or
--// (at your option) any later version.
--//
--// This source file is distributed in the hope that it will be useful,
--// but WITHOUT ANY WARRANTY; without even the implied warranty of
--// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
--// GNU General Public License for more details.
--//
--// You should have received a copy of the GNU General Public License
--// along with this program.  If not, see <http://www.gnu.org/licenses/>.
--//

Library ieee;
USE ieee.std_logic_1164.all;
USE ieee.std_logic_unsigned.all ;
USE ieee.numeric_std.all ;

entity UART is
    port
    (
        Tx  : OUT std_logic ;
        Rx  : IN std_logic ;
        clk, reset, r, w : IN std_logic ;
        data_ready : OUT std_logic:='0';
        ready : OUT std_logic:='1';
        ra : OUT std_logic:='0';
        wa : OUT std_logic:='0';
        data_in : IN std_logic_vector (7 downto 0);
        data_out :OUT std_logic_vector (7 downto 0);
        speed: IN std_logic_vector (14 downto 0) := std_logic_vector(to_unsigned(95, 15)) --natural range 0 to 32768:=95
    );
end UART;

Architecture Behavior of UART is

constant rblen:natural:=1024;
constant tblen:natural:=1024;
--constant divider:natural :=191; --@22MHz 191 -- @11Mhz 95=115200
type FIFO_t is array (0 to tblen-1) of std_logic_vector(9 downto 2);
type FIFO_r is array (0 to rblen-1) of std_logic_vector(9 downto 2);
Signal tFIFO: FIFO_t;
    --attribute ramstyle : string;
    --attribute ramstyle of tFIFO : signal is "distributed";
Signal rFIFO: FIFO_r;
    --attribute ramstyle of rFIFO : signal is "distributed";
Signal inb,outb: std_logic_vector(9 downto 2);
Signal rcounter,tcounter :natural range 0 to 32768:=1;
signal dr: boolean:=false;
signal rd:boolean :=true;
signal rptr1, rptr2: natural range 0 to rblen := 0;
signal tptr1, tptr2: natural range 0 to tblen := 0;
signal rstate,tstate: natural range 0 to 15 :=0 ;
signal rx0,rx1:std_logic:='1';
-- 2-flop synchronizer for the asynchronous Rx pin; only rx_sync is used below
signal rx_meta,rx_sync:std_logic:='1';
attribute ASYNC_REG : string;
attribute ASYNC_REG of rx_meta : signal is "TRUE";
attribute ASYNC_REG of rx_sync : signal is "TRUE";

begin

    process (clk)

    variable wa_flag,ra_flag:boolean :=false ;

    begin
        if  clk'EVENT  and clk = '1' then
            rx_meta<=Rx; rx_sync<=rx_meta;
            if (reset='1') then
                rptr1<=0; rptr2<=0; data_ready<='0'; ready<='1'; rcounter<=1; rstate<=0; tstate<=0;
                tcounter<=1; tptr1<=0; tptr2<=0; dr<=false; rd<=true; wa_flag:=false; ra_flag:=false;
                Tx<='1';  rx0<='1'; rx1<='1'; --rFIFO<=(OTHERS=>"00000000");
                ra <= '0'; wa <= '0';
            else
                rcounter<=rcounter+1;
                tcounter<=tcounter+1;
                rx1<=rx_sync; rx0<=rx1;
                if rcounter=speed or (rstate=0 and rx1='0' and rx0='0' and rx_sync='0') then
                    if rstate=0 and rx_sync='0' and rx1='0' and rx0='0' then
                        rcounter<=to_integer(unsigned(speed))/2;
                        rstate<=1;
                    elsif rstate=1 then
                        rstate<=rstate+1;
                        rcounter<=1;
                    elsif rstate>0 and rstate<10 then
                        inb(rstate)<=rx_sync;
                        rcounter<=1;
                        rstate<=rstate+1;
                    elsif rstate=10 then
                        rcounter<=1;
                        rstate<=0;
                        rFIFO(rptr2)<=inb;
                        if rptr2+1<rblen then
                            if rptr2+1 /= rptr1 then
                                rptr2<=rptr2+1;
                            end if;
                        else
                            if rptr1/=0 then
                                rptr2<=0;
                            end if;
                        end if;
                        data_ready<='1'; dr<=true;
                    else
                        rcounter<=1;
                    end if;
                end if;

                if tcounter=speed then

                    if tstate=0 and ( tptr1/=tptr2 or rd=false) then
                        tcounter<=1;
                        Tx<='0';
                        outb<=tFIFO(tptr1);
                        tstate<=2;
                    elsif tstate>1 and tstate<10 then
                        TX<=outb(tstate);
                        tcounter<=1;
                        tstate<=tstate+1;
                    elsif tstate=10 then
                        Tx<='1';
                        tcounter<=1;
                        tstate<=0;
                        if tptr1<tblen-1 then tptr1<=tptr1+1; else tptr1<=0; end if;
                        ready<='1'; rd<=true;
                    else
                        tcounter<=1;
                        Tx<='1';
                    end if;
                end if;

                if r='1' and ra_flag=false then
                    if dr then
                        data_out<=rFIFO(rptr1);
                        if rptr1+1<rblen then
                            rptr1<=rptr1+1;
                            if rptr1+1 = rptr2 then data_ready<='0'; dr<=false; end if;
                        else
                            rptr1<=0;
                            if rptr2=0 then data_ready<='0'; dr<=false; end if;
                        end if;
                    end if;
                    ra_flag:=true;
                    ra <= '1';
                else
                    if r='0' then
                        ra_flag:=false;
                        ra <= '0';
                    end if;
                    if dr=true then data_out<=rFIFO(rptr1); end if;
                end if;

                if w='1' and rd=true and wa_flag=false then
                    wa_flag:=true;
                    wa <= '1';
                    tFIFO(tptr2)<=data_in;
                    if tptr2<tblen-1 then
                        if tptr2+1=tptr1 then  ready<='0'; rd<=false; end if;
                        tptr2<=tptr2+1;
                    else
                        tptr2<=0;
                        if tptr1=0 then ready<='0'; rd<=false;    end if;
                    end if;
                else
                    if w='0' then
                        wa_flag:=false;
                        wa <= '0';
                    end if;
                end if;
            end if;
        end if;
    end process;
end behavior;
